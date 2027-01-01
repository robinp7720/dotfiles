//! One preference row per setting kind.
use adw::prelude::*;
use gtk::{gdk, gio, glib};
use serde_json::{Value, json};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

use crate::setting::{Kind, Setting, State, get, listed, move_item, toggle_item};

/// A widget and the function that puts a loaded value into it.
type Control = (gtk::Widget, Box<dyn Fn(&Value)>);

pub struct Row {
    pub widget: gtk::Widget,
    setting: &'static Setting,
    reset: gtk::Button,
    show: Box<dyn Fn(&Value)>,
    /// Set while values come from a backend, so they are not saved again.
    updating: Rc<Cell<bool>>,
}

impl Row {
    pub fn update(&self, state: &State) {
        self.updating.set(true);
        if let Some(value) = get(&state.values, self.setting.path) {
            (self.show)(value);
        }
        self.reset
            .set_visible(get(&state.overrides, self.setting.path).is_some());
        self.updating.set(false);
    }

    /// `changed` receives the new value, or null to restore the default.
    pub fn new(setting: &'static Setting, changed: impl Fn(Value) + 'static) -> Self {
        let updating = Rc::new(Cell::new(false));
        let changed: Rc<dyn Fn(Value)> = Rc::new(changed);
        let send: Rc<dyn Fn(Value)> = {
            let (updating, changed) = (updating.clone(), changed.clone());
            Rc::new(move |value| {
                if !updating.get() {
                    changed(value);
                }
            })
        };
        let reset = gtk::Button::builder()
            .icon_name("edit-undo-symbolic")
            .tooltip_text("Restore default")
            .valign(gtk::Align::Center)
            .visible(false)
            .css_classes(["flat"])
            .build();
        reset.update_property(&[gtk::accessible::Property::Label(&format!(
            "Restore default for {}",
            setting.title
        ))]);
        reset.connect_clicked(move |_| changed(Value::Null));

        let (widget, show): Control = match &setting.kind {
            Kind::Switch => {
                let row = adw::SwitchRow::builder()
                    .title(setting.title)
                    .subtitle(setting.subtitle)
                    .build();
                row.add_suffix(&reset);
                row.connect_active_notify(move |row| send(row.is_active().into()));
                let show = row.clone();
                (
                    row.upcast(),
                    Box::new(move |value| show.set_active(value.as_bool().unwrap_or_default())),
                )
            }
            Kind::Number {
                min,
                max,
                step,
                digits,
            } => {
                let row = adw::SpinRow::with_range(*min, *max, *step);
                row.set_title(setting.title);
                row.set_subtitle(setting.subtitle);
                row.set_digits(*digits);
                row.add_suffix(&reset);
                let digits = *digits;
                row.connect_value_notify(move |row| {
                    send(if digits == 0 {
                        json!(row.value().round() as i64)
                    } else {
                        // Avoid storing noise such as 0.15000000000000002.
                        let scale = 10_f64.powi(digits as i32);
                        json!((row.value() * scale).round() / scale)
                    });
                });
                let (show, max) = (row.clone(), *max);
                (
                    row.upcast(),
                    Box::new(move |value| {
                        let value = value.as_f64().unwrap_or_default();
                        // Show a larger hand-written value instead of clamping it.
                        show.adjustment().set_upper(max.max(value));
                        show.set_value(value);
                    }),
                )
            }
            Kind::Choice(choices) => choice_row(setting, &reset, send, {
                let choices: Vec<_> = choices
                    .iter()
                    .map(|(value, label)| (value.to_string(), label.to_string()))
                    .collect();
                move || choices.clone()
            }),
            Kind::Delay(delays) => choice_row(setting, &reset, send, || {
                let mut choices: Vec<_> = delays
                    .iter()
                    .map(|seconds| (seconds.to_string(), duration(*seconds)))
                    .collect();
                choices.push((String::new(), "Never".to_string()));
                choices
            }),
            Kind::Monitor => choice_row(setting, &reset, send, monitors),
            Kind::Items { items, movable } => items_row(setting, &reset, send, items, movable),
        };
        Self {
            widget,
            setting,
            reset,
            show,
            updating,
        }
    }
}

fn duration(seconds: u32) -> String {
    let parts: Vec<String> = [
        (seconds / 3600, "h"),
        (seconds / 60 % 60, "min"),
        (seconds % 60, "s"),
    ]
    .into_iter()
    .filter(|(amount, _)| *amount > 0)
    .map(|(amount, unit)| format!("{amount} {unit}"))
    .collect();
    parts.join(" ")
}

fn monitors() -> Vec<(String, String)> {
    let Some(display) = gdk::Display::default() else {
        return Vec::new();
    };
    display
        .monitors()
        .iter::<gdk::Monitor>()
        .flatten()
        .filter_map(|monitor| {
            let connector = monitor.connector()?.to_string();
            let label = match monitor.model() {
                Some(model) if !model.is_empty() => format!("{connector} ({model})"),
                _ => connector.clone(),
            };
            Some((connector, label))
        })
        .collect()
}

fn choice_row(
    setting: &'static Setting,
    reset: &gtk::Button,
    send: Rc<dyn Fn(Value)>,
    choices: impl Fn() -> Vec<(String, String)> + 'static,
) -> Control {
    let row = adw::ComboRow::builder()
        .title(setting.title)
        .subtitle(setting.subtitle)
        .build();
    row.add_suffix(reset);
    let values = Rc::new(RefCell::new(Vec::<String>::new()));
    {
        let values = values.clone();
        row.connect_selected_notify(move |row| {
            let value = values.borrow().get(row.selected() as usize).cloned();
            if let Some(value) = value {
                send(value.into());
            }
        });
    }
    let show = row.clone();
    (
        row.upcast(),
        Box::new(move |value| {
            let mut choices = choices();
            let current = value.as_str().unwrap_or_default();
            if !choices.iter().any(|(value, _)| value == current) {
                let label = match setting.kind {
                    Kind::Monitor if current.is_empty() => "Automatic".to_string(),
                    Kind::Monitor => format!("{current} (disconnected)"),
                    Kind::Delay(_) => current.parse().map_or(current.to_string(), duration),
                    _ => current.to_string(),
                };
                let choice = (current.to_string(), label);
                // Keep an unlisted delay in order; anything else goes last.
                let seconds = |value: &str| value.parse::<u32>().unwrap_or(u32::MAX);
                let position = match setting.kind {
                    Kind::Delay(_) => {
                        choices.partition_point(|(value, _)| seconds(value) < seconds(current))
                    }
                    _ => choices.len(),
                };
                choices.insert(position, choice);
            }
            let selected = choices.iter().position(|(value, _)| value == current);
            let labels: Vec<&str> = choices.iter().map(|(_, label)| label.as_str()).collect();
            show.set_model(Some(&gtk::StringList::new(&labels)));
            values.replace(choices.iter().map(|(value, _)| value.clone()).collect());
            show.set_selected(selected.unwrap_or_default() as u32);
        }),
    )
}

/// The switches of an item list, and the order they are shown in.
struct Items {
    row: adw::ExpanderRow,
    items: &'static [(&'static str, &'static str)],
    movable: &'static [&'static str],
    current: RefCell<Vec<String>>,
    shown: RefCell<Vec<String>>,
    lines: RefCell<Vec<Line>>,
    send: Rc<dyn Fn(Value)>,
}

struct Line {
    name: &'static str,
    switch: adw::SwitchRow,
    /// Move earlier, move later.
    buttons: Option<[gtk::Button; 2]>,
}

impl Items {
    fn order(&self) -> Vec<&'static str> {
        self.items.iter().map(|(name, _)| *name).collect()
    }

    fn change(&self, next: Vec<String>) {
        // Equal while showing a loaded value, which `send` ignores anyway.
        if next != *self.current.borrow() {
            self.current.replace(next.clone());
            self.arrange();
            (self.send)(next.into());
        }
    }

    /// Put the rows in order and disable moves past either end.
    fn arrange(&self) {
        let current = self.current.borrow();
        let order = listed(&current, &self.order(), self.movable);
        let lines = self.lines.borrow();
        if *self.shown.borrow() != order {
            for line in lines.iter().filter(|line| line.switch.parent().is_some()) {
                self.row.remove(&line.switch);
            }
            for name in &order {
                if let Some(line) = lines.iter().find(|line| line.name == name) {
                    self.row.add_row(&line.switch);
                }
            }
            self.shown.replace(order);
        }
        for line in lines.iter() {
            for (button, earlier) in line.buttons.iter().flatten().zip([true, false]) {
                let next = move_item(&current, self.movable, line.name, earlier);
                button.set_sensitive(next != *current);
            }
        }
        self.row.set_subtitle(&format!("{} shown", current.len()));
    }

    fn shift(&self, name: &str, earlier: bool) {
        let next = move_item(&self.current.borrow(), self.movable, name, earlier);
        self.change(next);
        // Moving the row dropped the focus. At the end, use the other button.
        let lines = self.lines.borrow();
        if let Some([up, down]) = lines
            .iter()
            .find(|line| line.name == name)
            .and_then(|line| line.buttons.as_ref())
        {
            let (pressed, other) = if earlier { (up, down) } else { (down, up) };
            if !pressed.grab_focus() {
                other.grab_focus();
            }
        }
    }
}

fn items_row(
    setting: &'static Setting,
    reset: &gtk::Button,
    send: Rc<dyn Fn(Value)>,
    items: &'static [(&'static str, &'static str)],
    movable: &'static [&'static str],
) -> Control {
    let row = adw::ExpanderRow::builder().title(setting.title).build();
    row.add_suffix(reset);
    let list = Rc::new(Items {
        row: row.clone(),
        items,
        movable,
        current: RefCell::default(),
        shown: RefCell::default(),
        lines: RefCell::default(),
        send,
    });
    for (name, label) in items {
        let switch = adw::SwitchRow::builder().title(*label).build();
        let weak = Rc::downgrade(&list);
        switch.connect_active_notify(move |switch| {
            if let Some(list) = weak.upgrade() {
                let next = toggle_item(
                    &list.current.borrow(),
                    &list.order(),
                    name,
                    switch.is_active(),
                );
                list.change(next);
            }
        });
        let buttons = movable.contains(name).then(|| {
            [
                ("go-up-symbolic", "earlier", true),
                ("go-down-symbolic", "later", false),
            ]
            .map(|(icon, direction, earlier)| {
                let button = gtk::Button::builder()
                    .icon_name(icon)
                    .tooltip_text(format!("Move {direction}"))
                    .valign(gtk::Align::Center)
                    .css_classes(["flat"])
                    .build();
                button.update_property(&[gtk::accessible::Property::Label(&format!(
                    "Move {label} {direction}"
                ))]);
                let weak = Rc::downgrade(&list);
                button.connect_clicked(move |_| {
                    if let Some(list) = weak.upgrade() {
                        list.shift(name, earlier);
                    }
                });
                switch.add_suffix(&button);
                button
            })
        });
        list.lines.borrow_mut().push(Line {
            name,
            switch,
            buttons,
        });
    }
    (
        row.upcast(),
        Box::new(move |value| {
            let names: Vec<String> = value
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|name| name.as_str().map(str::to_string))
                .collect();
            list.current.replace(names.clone());
            for line in list.lines.borrow().iter() {
                line.switch
                    .set_active(names.iter().any(|item| item == line.name));
            }
            list.arrange();
        }),
    )
}

pub fn tool_row(tool: &'static crate::pages::Tool) -> Option<adw::ActionRow> {
    glib::find_program_in_path(tool.command[0])?;
    let row = adw::ActionRow::builder()
        .title(tool.title)
        .subtitle(tool.subtitle)
        .activatable(true)
        .build();
    row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
    row.connect_activated(|row| {
        let arguments: Vec<_> = tool.command.iter().map(std::ffi::OsStr::new).collect();
        if let Err(error) = gio::Subprocess::newv(&arguments, gio::SubprocessFlags::NONE) {
            row.set_subtitle(&format!("Could not open: {}", error.message()));
        }
    });
    Some(row)
}
