//! Reduced motion is GNOME's animation setting, which GTK apps, Vigil, Luma and
//! browsers follow. Hyprland has its own switch, so both change together.
use anyhow::Result;
use serde_json::{Map, Value, json};
use std::process::Command;

use crate::{hyprland, setting::State, vigil::run};

pub const NAME: &str = "reduce";

fn gsettings(arguments: &[&str]) -> Result<String> {
    let (action, value) = arguments.split_first().expect("an action");
    run(Command::new("gsettings")
        .args([action, "org.gnome.desktop.interface", "enable-animations"])
        .args(value))
}

pub fn load() -> Result<State> {
    let reduce = gsettings(&["get"])?.trim() == "false";
    Ok(State {
        values: json!({NAME: reduce}),
        overrides: if reduce {
            json!({NAME: true})
        } else {
            json!({})
        },
        ..State::default()
    })
}

pub fn save(patch: Map<String, Value>) -> Result<State> {
    let reduce = patch.get(NAME).and_then(Value::as_bool).unwrap_or(false);
    let before = load()?.values[NAME] == true;
    apply(reduce)?;
    if let Err(error) = hyprland::reduce_motion(reduce) {
        let _ = apply(before);
        return Err(error);
    }
    load()
}

fn apply(reduce: bool) -> Result<String> {
    if reduce {
        gsettings(&["set", "false"])
    } else {
        gsettings(&["reset"])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::setting::get;

    /// Briefly reduces motion in the running Hyprland session, then restores it.
    #[test]
    #[ignore]
    fn live_session_reduces_motion_and_restores_it() {
        let windows = || hyprland::load().unwrap();
        let before = windows();
        assert_eq!(load().unwrap().values[NAME], false);
        assert!(get(&before.overrides, "animations.enabled").is_none());

        let patch = |value: Value| json!({NAME: value}).as_object().unwrap().clone();
        let reduced = save(patch(true.into()));
        let during = windows();
        let restored = save(patch(Value::Null)).unwrap();

        assert_eq!(reduced.unwrap().overrides[NAME], true);
        assert_eq!(
            get(&during.values, "animations.enabled"),
            Some(&json!(false))
        );
        assert_eq!(restored.values[NAME], false);
        assert_eq!(windows().values, before.values);
        assert_eq!(windows().overrides, before.overrides);
    }
}
