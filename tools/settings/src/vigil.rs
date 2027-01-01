//! Vigil validates and stores its own overrides; see `vigil config --help`.
use anyhow::{Context, Result, bail};
use serde_json::{Map, Value};
use std::process::Command;

use crate::{file::script, setting::State};

pub fn load() -> Result<State> {
    config(&["show"])
}

pub fn save(patch: Map<String, Value>) -> Result<State> {
    let moved = patch.contains_key("primary_output");
    let state = config(&["set", &Value::Object(patch).to_string()])?;
    if moved {
        publish_main_monitor();
    }
    Ok(state)
}

pub fn reset() -> Result<State> {
    let state = config(&["reset"])?;
    publish_main_monitor();
    Ok(state)
}

/// The login screen can't read this home directory. It uses a published copy of
/// the main monitor, which the wallpaper watcher also refreshes at every login.
fn publish_main_monitor() {
    match script("awww_wallpaper_watcher.sh")
        .arg("--greeter-only")
        .spawn()
    {
        Ok(mut child) => drop(std::thread::spawn(move || child.wait())),
        Err(error) => eprintln!("Could not update the login screen: {error}"),
    }
}

pub fn restart() -> Result<State> {
    run(Command::new("systemctl").args(["--user", "restart", "vigil.service"]))?;
    // The service is active before its control socket accepts requests.
    let mut state = load()?;
    for _ in 0..20 {
        if state.reload_error.is_none() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(250));
        state = load()?;
    }
    Ok(state)
}

fn config(args: &[&str]) -> Result<State> {
    parse(&run(Command::new("vigil").arg("config").args(args))?)
}

fn parse(output: &str) -> Result<State> {
    let mut view: Value = serde_json::from_str(output).context("unexpected reply from Vigil")?;
    let text = |value: &Value| value.as_str().map(str::to_string);
    Ok(State {
        restart_required: view["restart_required"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(text)
            .collect(),
        error: text(&view["error"]),
        reload_error: text(&view["reload_error"]),
        values: view["effective"].take(),
        overrides: view["overrides"].take(),
    })
}

pub fn run(command: &mut Command) -> Result<String> {
    let program = command.get_program().to_string_lossy().to_string();
    let output = command
        .output()
        .with_context(|| format!("could not run {program}"))?;
    if !output.status.success() {
        let error = String::from_utf8_lossy(&output.stderr).trim().to_string();
        // A Vigil from before `vigil config` prints several lines of usage.
        match error.lines().next() {
            Some(line) => bail!("{line}"),
            None => bail!("{program} exited with {}", output.status),
        }
    }
    Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replies_are_split_into_values_overrides_and_status() {
        let state = parse(
            r#"{"effective":{"experience":{"motion":"calm"}},"overrides":{},"error":null,
                "restart_required":["notifications"],"reload_error":"offline"}"#,
        )
        .unwrap();
        assert_eq!(state.values["experience"]["motion"], "calm");
        assert_eq!(state.restart_required, ["notifications"]);
        assert!(state.error.is_none());
        assert_eq!(state.reload_error.as_deref(), Some("offline"));
        assert!(parse("usage").is_err());
    }
}
