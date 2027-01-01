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
    /// An ordered list shown as switches. New items keep this order. Those named
    /// in `movable` can be rearranged; the program places the rest itself.
    Items {
        items: &'static [(&'static str, &'static str)],
        movable: &'static [&'static str],
    },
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

/// Swap an item with the nearest movable one before or after it.
pub fn move_item(current: &[String], movable: &[&str], item: &str, earlier: bool) -> Vec<String> {
    let mut items = current.to_vec();
    let places: Vec<usize> = (0..items.len())
        .filter(|index| movable.contains(&items[*index].as_str()))
        .collect();
    if let Some(place) = places.iter().position(|index| items[*index] == item) {
        let other = if earlier {
            place.checked_sub(1)
        } else {
            Some(place + 1)
        };
        if let Some(other) = other.and_then(|other| places.get(other)) {
            items.swap(places[place], *other);
        }
    }
    items
}

/// Every item in the order to list it: fixed ones first, then the movable ones
/// as they appear, with hidden ones where switching them on would put them.
pub fn listed(current: &[String], order: &[&str], movable: &[&str]) -> Vec<String> {
    let all = order.iter().fold(current.to_vec(), |items, name| {
        if items.iter().any(|item| item == name) {
            items
        } else {
            toggle_item(&items, order, name, true)
        }
    });
    let fixed = order.iter().filter(|name| !movable.contains(name));
    fixed
        .map(|name| name.to_string())
        .chain(
            all.into_iter()
                .filter(|name| movable.contains(&name.as_str())),
        )
        .collect()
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
    fn only_movable_items_trade_places() {
        let items = |names: &str| names.split(' ').map(String::from).collect::<Vec<_>>();
        let movable = ["a", "b", "c", "d"];
        let current = items("a fixed b c");
        let moved = |item, earlier| move_item(&current, &movable, item, earlier);
        assert_eq!(moved("b", true), items("b fixed a c"));
        assert_eq!(moved("b", false), items("a fixed c b"));
        // The ends, and items that are hidden or fixed, stay.
        for (item, earlier) in [("a", true), ("c", false), ("d", true), ("fixed", true)] {
            assert_eq!(moved(item, earlier), current);
        }
        let order = ["fixed", "other", "a", "b", "c", "d"];
        assert_eq!(
            listed(&items("c x fixed a"), &order, &movable),
            items("fixed other b c a d")
        );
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
