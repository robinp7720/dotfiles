//! Hyprland overrides live in `~/.config/hypr/settings.lua`, which
//! `hyprland.lua` loads last. Each setting occupies one generated line.
use anyhow::{Context, Result, bail};
use serde_json::{Map, Value, json};
use std::{
    io::Write,
    path::{Path, PathBuf},
    process::Command,
};

use crate::{
    setting::{State, get, insert},
    vigil::run,
};

pub const PATHS: [&str; 7] = [
    "general.gaps_in",
    "general.gaps_out",
    "general.border_size",
    "decoration.blur.enabled",
    "animations.enabled",
    "input.sensitivity",
    "input.touchpad.natural_scroll",
];

const HEADER: &str = "-- Written by Desktop Settings. Delete a line to restore the value from\n\
                      -- hyprland-config/, or delete this file to restore all of them.\n";

pub fn available() -> bool {
    std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some_and(|value| !value.is_empty())
}

fn file() -> PathBuf {
    gtk::glib::user_config_dir().join("hypr/settings.lua")
}

fn read(path: &Path) -> Result<String> {
    match std::fs::read_to_string(path) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        other => other.with_context(|| format!("could not read {}", path.display())),
    }
}

pub fn load() -> Result<State> {
    if !available() {
        bail!("Hyprland is not running");
    }
    let mut values = Map::new();
    for path in PATHS {
        let reply =
            run(Command::new("hyprctl").args(["getoption", &path.replace('.', ":"), "-j"]))?;
        let value =
            option_value(&reply).with_context(|| format!("Hyprland did not report {path}"))?;
        insert(&mut values, path, value);
    }
    Ok(State {
        values: Value::Object(values),
        overrides: Value::Object(parse(&read(&file())?)),
        ..State::default()
    })
}

pub fn save(patch: Map<String, Value>) -> Result<State> {
    let path = file();
    let before = read(&path)?;
    write(&path, &update(&before, &Value::Object(patch)))?;
    if let Err(error) = reload() {
        write(&path, &before)?;
        let _ = reload();
        return Err(error.context("Hyprland rejected the change"));
    }
    load()
}

/// Leave monitors alone: a mode script or a cast may own their current layout.
fn reload() -> Result<()> {
    run(Command::new("hyprctl").args(["reload", "config-only"]))?;
    let errors = run(Command::new("hyprctl").args(["configerrors", "-j"]))?;
    let errors: Vec<String> = serde_json::from_str(&errors).unwrap_or_default();
    match errors.iter().find(|error| error.contains("settings.lua")) {
        Some(error) => bail!("{}", error.trim()),
        None => Ok(()),
    }
}

fn option_value(reply: &str) -> Option<Value> {
    let reply: Value = serde_json::from_str(reply).ok()?;
    if let Some(value) = ["bool", "int", "float"]
        .iter()
        .find_map(|kind| reply.get(kind))
    {
        return Some(value.clone());
    }
    // Gaps are reported per side. This app only sets them evenly.
    let sides = reply.get("css")?.as_str()?;
    sides
        .split(' ')
        .next()?
        .parse::<i64>()
        .ok()
        .map(|n| json!(n))
}

/// The text around a value, such as `hl.config({ general = { gaps_in = ` and ` } })`.
fn frame(path: &str) -> (String, String) {
    let keys: Vec<&str> = path.split('.').collect();
    (
        format!("hl.config({{ {} = ", keys.join(" = { ")),
        format!("{})", " }".repeat(keys.len())),
    )
}

fn parse_line(line: &str) -> Option<(&'static str, Value)> {
    PATHS.into_iter().find_map(|path| {
        let (before, after) = frame(path);
        let value = line.strip_prefix(&before)?.strip_suffix(&after)?;
        Some((path, serde_json::from_str(value).ok()?))
    })
}

fn parse(text: &str) -> Map<String, Value> {
    let mut values = Map::new();
    for (path, value) in text.lines().filter_map(parse_line) {
        insert(&mut values, path, value);
    }
    values
}

/// Rewrite changed lines and keep anything else found in the file.
fn update(text: &str, patch: &Value) -> String {
    let mut lines: Vec<String> = text
        .strip_prefix(HEADER)
        .unwrap_or(text)
        .lines()
        .filter(|line| parse_line(line).is_none_or(|(path, _)| get(patch, path).is_none()))
        .map(str::to_string)
        .collect();
    for path in PATHS {
        if let Some(value) = get(patch, path).filter(|value| !value.is_null()) {
            let (before, after) = frame(path);
            lines.push(format!("{before}{value}{after}"));
        }
    }
    if lines.is_empty() {
        return String::new();
    }
    format!("{HEADER}{}\n", lines.join("\n"))
}

fn write(path: &Path, text: &str) -> Result<()> {
    if text.is_empty() {
        return match std::fs::remove_file(path) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error.into()),
            _ => Ok(()),
        };
    }
    let directory = path.parent().context("invalid settings path")?;
    // Hyprland watches this file, so it must never see a partial write.
    let mut file = tempfile::NamedTempFile::new_in(directory)?;
    file.write_all(text.as_bytes())?;
    file.persist(path)
        .with_context(|| format!("could not write {}", path.display()))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settings_round_trip_one_line_each() {
        let patch = json!({"general": {"gaps_in": 8}, "decoration": {"blur": {"enabled": false}},
                           "input": {"sensitivity": -0.2}});
        let text = update("", &patch);
        assert!(text.contains("\nhl.config({ general = { gaps_in = 8 } })\n"));
        assert!(text.contains("\nhl.config({ decoration = { blur = { enabled = false } } })\n"));
        assert_eq!(Value::Object(parse(&text)), patch);

        let text = update(&text, &json!({"general": {"gaps_in": 3, "gaps_out": 4}}));
        assert_eq!(text.matches("gaps_in").count(), 1);
        assert_eq!(text.matches("Written by").count(), 1);
        assert_eq!(
            parse(&text)["general"],
            json!({"gaps_in": 3, "gaps_out": 4})
        );
    }

    #[test]
    fn resets_remove_lines_and_hand_written_ones_survive() {
        let text = update(
            "hl.config({ general = { layout = \"master\" } })\n",
            &json!({"animations": {"enabled": false}}),
        );
        let text = update(&text, &json!({"animations": {"enabled": null}}));
        assert!(text.contains("layout = \"master\"") && !text.contains("animations"));
        let only = update("", &json!({"animations": {"enabled": false}}));
        assert_eq!(update(&only, &json!({"animations": {"enabled": null}})), "");
    }

    /// Briefly changes the gaps of the running session, then restores them.
    #[test]
    #[ignore]
    fn live_session_applies_and_resets() {
        let before = load().unwrap();
        assert!(get(&before.overrides, "general.gaps_in").is_none());
        let gap = get(&before.values, "general.gaps_in").unwrap().clone();
        let next = json!(gap.as_i64().unwrap() + 1);

        let patch = |value: Value| json!({"general": {"gaps_in": value}});
        let changed = save(patch(next.clone()).as_object().unwrap().clone()).unwrap();
        let restored = save(patch(Value::Null).as_object().unwrap().clone()).unwrap();

        assert_eq!(get(&changed.values, "general.gaps_in"), Some(&next));
        assert_eq!(get(&changed.overrides, "general.gaps_in"), Some(&next));
        assert_eq!(restored.values, before.values);
        assert_eq!(restored.overrides, before.overrides);
    }

    #[test]
    fn option_replies_cover_every_type_in_use() {
        for (reply, value) in [
            (r#"{"int": 2, "set": true}"#, json!(2)),
            (r#"{"float": -0.5}"#, json!(-0.5)),
            (r#"{"bool": true}"#, json!(true)),
            (r#"{"css": "5 5 5 5"}"#, json!(5)),
        ] {
            assert_eq!(option_value(reply), Some(value));
        }
        assert_eq!(option_value("no such option"), None);
    }
}
