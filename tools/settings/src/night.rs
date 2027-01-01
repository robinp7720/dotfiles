//! `scripts/night_light.sh` owns the night light: Luma and Vigil use it too.
use anyhow::{Context, Result};
use serde_json::{Map, Value, json};

use crate::{file::script, setting::State, vigil::run};

#[cfg(test)]
pub const NAMES: [&str; 2] = ["enabled", "kelvin"];
const DEFAULT: &str = "4000";

pub fn load() -> Result<State> {
    parse(&run(script("night_light.sh").arg("show"))?)
}

pub fn save(patch: Map<String, Value>) -> Result<State> {
    for arguments in commands(&patch) {
        run(script("night_light.sh").args(arguments))?;
    }
    load()
}

/// The temperature comes first, so switching on never shows the old one.
fn commands(patch: &Map<String, Value>) -> Vec<Vec<String>> {
    let mut commands = Vec::new();
    if let Some(kelvin) = patch.get("kelvin") {
        let kelvin = kelvin.as_i64().map_or(DEFAULT.into(), |n| n.to_string());
        commands.push(vec!["set".into(), kelvin]);
    }
    if let Some(enabled) = patch.get("enabled").and_then(Value::as_bool) {
        commands.push(vec![if enabled { "on" } else { "off" }.into()]);
    }
    commands
}

fn parse(output: &str) -> Result<State> {
    let view: Value =
        serde_json::from_str(output).context("unexpected reply from the night light")?;
    Ok(State {
        // On or off is the state of this session, so there is no default to restore.
        overrides: match view["changed"].as_bool() {
            Some(true) => json!({"kelvin": view["kelvin"]}),
            _ => json!({}),
        },
        values: view,
        ..State::default()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replies_and_changes_match_the_script() {
        let state = parse(r#"{"enabled": true, "kelvin": 3500, "changed": true}"#).unwrap();
        assert_eq!(state.values["enabled"], true);
        assert_eq!(state.overrides, json!({"kelvin": 3500}));
        let state = parse(r#"{"enabled": false, "kelvin": 4000, "changed": false}"#).unwrap();
        assert_eq!(state.overrides, json!({}));

        let patch = json!({"enabled": true, "kelvin": 3000});
        assert_eq!(
            commands(patch.as_object().unwrap()),
            [vec!["set", "3000"], vec!["on"]]
        );
        let patch = json!({"kelvin": null});
        assert_eq!(commands(patch.as_object().unwrap()), [["set", DEFAULT]]);
        let script = include_str!("../../../scripts/night_light.sh");
        assert!(script.contains(&format!("DEFAULT_KELVIN={DEFAULT}\n")));
    }
}
