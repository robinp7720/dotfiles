//! Settings are plain data, so both backends share one set of widgets.
use serde_json::{Map, Value};

pub enum Kind {
    Switch,
    Number {
        min: f64,
        max: f64,
        step: f64,
        digits: u32,
    },
    Choice(&'static [(&'static str, &'static str)]),
    /// Seconds to wait, as text. Empty means never.
    Delay(&'static [u32]),
    /// A connected monitor, or the saved one if it is unplugged.
    Monitor,
    /// An ordered list shown as switches. New items keep this order.
    Items(&'static [(&'static str, &'static str)]),
}

pub struct Setting {
    /// Dotted path in the owner's configuration.
    pub path: &'static str,
    pub title: &'static str,
    pub subtitle: &'static str,
    pub kind: Kind,
}

/// What a backend reports after loading or saving.
#[derive(Default)]
pub struct State {
    pub values: Value,
    /// The subset changed on this machine; these rows offer a reset.
    pub overrides: Value,
    pub restart_required: Vec<String>,
    /// The saved settings are invalid and ignored.
    pub error: Option<String>,
    /// Saved, but the running program could not pick it up.
    pub reload_error: Option<String>,
}

pub fn get<'a>(values: &'a Value, path: &str) -> Option<&'a Value> {
    path.split('.')
        .try_fold(values, |value, key| value.get(key))
}

pub fn insert(patch: &mut Map<String, Value>, path: &str, value: Value) {
    match path.split_once('.') {
        None => {
            patch.insert(path.to_string(), value);
        }
        Some((section, rest)) => {
            let section = patch
                .entry(section)
                .or_insert_with(|| Value::Object(Map::new()));
            if let Value::Object(section) = section {
                insert(section, rest, value);
            }
        }
    }
}

/// Switch one item, placing a new one before the next item that is present.
pub fn toggle_item(current: &[String], order: &[&str], item: &str, active: bool) -> Vec<String> {
    let mut items: Vec<String> = current
        .iter()
        .filter(|name| *name != item)
        .cloned()
        .collect();
    if active {
        let position = order
            .iter()
            .skip_while(|name| **name != item)
            .skip(1)
            .find_map(|next| items.iter().position(|name| name == next))
            .unwrap_or(items.len());
        items.insert(position, item.to_string());
    }
    items
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn patches_nest_and_merge_sections() {
        let mut patch = Map::new();
        insert(&mut patch, "primary_output", json!("DP-1"));
        insert(&mut patch, "decoration.blur.enabled", json!(true));
        insert(&mut patch, "decoration.rounding", Value::Null);
        let patch = Value::Object(patch);
        assert_eq!(
            patch,
            json!({"primary_output": "DP-1",
                   "decoration": {"blur": {"enabled": true}, "rounding": null}})
        );
        assert_eq!(get(&patch, "decoration.blur.enabled"), Some(&json!(true)));
        assert_eq!(get(&patch, "decoration.missing.enabled"), None);
    }

    #[test]
    fn toggled_items_return_to_their_place() {
        let order = ["a", "b", "c", "d"];
        let items = |names: &[&str]| names.iter().map(|n| n.to_string()).collect::<Vec<_>>();
        assert_eq!(
            toggle_item(&items(&["a", "c"]), &order, "b", true),
            items(&["a", "b", "c"])
        );
        assert_eq!(
            toggle_item(&items(&["a"]), &order, "d", true),
            items(&["a", "d"])
        );
        assert_eq!(
            toggle_item(&items(&["c", "a"]), &order, "b", true),
            items(&["b", "c", "a"])
        );
        // Hand-written order and items this app does not know survive.
        assert_eq!(
            toggle_item(&items(&["d", "x", "a"]), &order, "a", false),
            items(&["d", "x"])
        );
    }
}
