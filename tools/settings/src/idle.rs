//! Idle delays are hypridle variables. Tracked defaults live in
//! `hypridle.defaults.conf`; this app writes `hypridle.local.conf`.
//!
//! Values stay strings because an empty one means "never". A zero would make
//! hypridle act immediately, so it is refused.
use anyhow::{Context, Result, bail};
use serde_json::{Map, Value};
use std::{path::PathBuf, process::Command, time::Duration};

use crate::{
    file::{read, write},
    setting::State,
    vigil::run,
};

pub const NAMES: [&str; 4] = [
    "dim_seconds",
    "lock_seconds",
    "screen_off_seconds",
    "suspend_seconds",
];
const UNIT: &str = "hypridle.service";
/// The countdown starts 30 seconds before the lock.
const MINIMUM: u32 = 60;
const HEADER: &str = "# Written by Desktop Settings. Delete a line to restore the value from\n\
                      # hypridle.defaults.conf, or delete this file to restore all of them.\n";

fn file(name: &str) -> PathBuf {
    gtk::glib::user_config_dir().join("hypr").join(name)
}

pub fn load() -> Result<State> {
    let mut values = parse(&read(&file("hypridle.defaults.conf"))?);
    if let Some(missing) = NAMES.iter().find(|name| !values.contains_key(**name)) {
        bail!("hypridle.defaults.conf does not set {missing}");
    }
    let overrides = parse(&read(&file("hypridle.local.conf"))?);
    values.extend(overrides.clone());
    Ok(State {
        values: Value::Object(values),
        overrides: Value::Object(overrides),
        ..State::default()
    })
}

pub fn save(patch: Map<String, Value>) -> Result<State> {
    let path = file("hypridle.local.conf");
    let defaults = parse(&read(&file("hypridle.defaults.conf"))?);
    let before = read(&path)?;
    write(&path, &update(&before, &defaults, &patch)?)?;
    if let Err(error) = restart() {
        write(&path, &before)?;
        let _ = restart();
        return Err(error.context("the idle service rejected the change"));
    }
    load()
}

/// hypridle only reads its configuration when it starts.
fn restart() -> Result<()> {
    let state = || -> Result<String> {
        let state =
            run(Command::new("systemctl").args(["--user", "show", "-P", "ActiveState", UNIT]))?;
        Ok(state.trim().to_string())
    };
    // TV mode stops it on purpose and starts it again with the new delays.
    if state()? == "inactive" {
        return Ok(());
    }
    // Several quick changes would otherwise reach systemd's start limit and
    // leave the session without an idle lock.
    run(Command::new("systemctl").args(["--user", "reset-failed", UNIT]))?;
    run(Command::new("systemctl").args(["--user", "restart", UNIT]))?;
    std::thread::sleep(Duration::from_millis(200));
    match state()?.as_str() {
        "active" => Ok(()),
        other => bail!("{UNIT} is {other}"),
    }
}

fn parse_line(line: &str) -> Option<(&'static str, &str)> {
    let (name, value) = line.trim().strip_prefix('$')?.split_once('=')?;
    let name = NAMES.into_iter().find(|known| *known == name.trim())?;
    Some((name, value.split('#').next().unwrap_or_default().trim()))
}

fn parse(text: &str) -> Map<String, Value> {
    text.lines()
        .filter_map(parse_line)
        .map(|(name, value)| (name.to_string(), value.into()))
        .collect()
}

/// Rewrite changed lines and keep anything else found in the file. Values
/// matching the default are dropped, so later changes to it still apply here.
fn update(text: &str, defaults: &Map<String, Value>, patch: &Map<String, Value>) -> Result<String> {
    let mut lines: Vec<String> = text
        .strip_prefix(HEADER)
        .unwrap_or(text)
        .lines()
        .filter(|line| parse_line(line).is_none_or(|(name, _)| !patch.contains_key(name)))
        .map(str::to_string)
        .collect();
    for name in NAMES {
        let Some(value) = patch.get(name).filter(|value| !value.is_null()) else {
            continue;
        };
        let seconds = value.as_str().context("a delay must be text")?;
        if !seconds.is_empty() && !seconds.parse::<u32>().is_ok_and(|n| n >= MINIMUM) {
            bail!("a delay must be at least {MINIMUM} seconds");
        }
        if defaults.get(name) != Some(value) {
            lines.push(format!("${name} = {seconds}").trim_end().to_string());
        }
    }
    if lines.is_empty() {
        return Ok(String::new());
    }
    Ok(format!("{HEADER}{}\n", lines.join("\n")))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn map(value: Value) -> Map<String, Value> {
        value.as_object().unwrap().clone()
    }

    fn defaults() -> Map<String, Value> {
        parse(include_str!("../../../hypr/hypridle.defaults.conf"))
    }

    #[test]
    fn tracked_defaults_cover_every_delay() {
        assert_eq!(defaults().len(), NAMES.len());
        assert_eq!(defaults()["lock_seconds"], "300");
    }

    #[test]
    fn delays_round_trip_and_never_is_an_empty_value() {
        let patch = map(json!({"lock_seconds": "600", "suspend_seconds": ""}));
        let text = update("", &defaults(), &patch).unwrap();
        assert!(text.ends_with("\n$lock_seconds = 600\n$suspend_seconds =\n"));
        assert_eq!(parse(&text), patch);

        // The default, or a reset, removes the line.
        let text = update(&text, &defaults(), &map(json!({"lock_seconds": "300"}))).unwrap();
        assert_eq!(parse(&text), map(json!({"suspend_seconds": ""})));
        let text = update(&text, &defaults(), &map(json!({"suspend_seconds": null}))).unwrap();
        assert_eq!(text, "");
    }

    #[test]
    fn values_that_would_act_at_once_are_refused() {
        for value in ["0", "30", "-5", "soon", "5; reboot", " "] {
            let patch = map(json!({"suspend_seconds": value}));
            assert!(update("", &defaults(), &patch).is_err(), "{value:?}");
        }
    }

    /// Restarts the running idle service more often than systemd normally
    /// allows, then restores the delays.
    #[test]
    #[ignore]
    fn live_service_survives_quick_changes() {
        let before = load().unwrap();
        assert_eq!(before.overrides, json!({}));
        let results: Vec<_> = ["3600", "", "7200", "3600", "", "7200", "3600"]
            .into_iter()
            .map(|value| save(map(json!({"suspend_seconds": value}))))
            .collect();
        let restored = save(map(json!({"suspend_seconds": null}))).unwrap();
        for result in results {
            result.unwrap();
        }
        assert_eq!(restored.values, before.values);
        assert!(!file("hypridle.local.conf").exists());
    }

    #[test]
    fn hand_written_lines_and_comments_survive() {
        let text = "$lock_seconds = 900 # long\nlistener {\n}\n";
        assert_eq!(parse(text)["lock_seconds"], "900");
        let text = update(text, &defaults(), &map(json!({"dim_seconds": "60"}))).unwrap();
        assert!(text.contains("900 # long\nlistener {\n}\n$dim_seconds = 60\n"));
    }
}
