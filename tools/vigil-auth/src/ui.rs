use gtk4::{self as gtk, gdk, gio, glib, prelude::*};
use gtk4_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use serde_json::Value;
use std::process::Command;

fn parse_output(niri: bool, data: &[u8]) -> Option<String> {
    let json: Value = serde_json::from_slice(data).ok()?;
    let output = if niri {
        &json
    } else {
        json.as_array()?.iter().find(|m| m["focused"] == true)?
    };
    Some(output["name"].as_str()?.to_owned())
}

fn focused_output() -> Option<String> {
    let niri = std::env::var_os("NIRI_SOCKET").is_some_and(|s| !s.is_empty());
    let args: &[&str] = if niri {
        &["niri", "msg", "-j", "focused-output"]
    } else {
        &["hyprctl", "-j", "monitors"]
    };
    let output = Command::new("timeout")
        .arg("0.5")
        .args(args)
        .output()
        .ok()?;
    parse_output(niri, &output.stdout)
}

pub fn monitor() -> Option<gdk::Monitor> {
    let monitors = gdk::Display::default()?.monitors();
    let first = monitors.item(0)?.downcast::<gdk::Monitor>().ok()?;
    if monitors.n_items() > 1
        && let Some(name) = focused_output()
    {
        for monitor in monitors.iter::<gdk::Monitor>().flatten() {
            if monitor.connector().as_deref() == Some(&name) {
                return Some(monitor);
            }
        }
    }
    Some(first)
}

fn label(text: &str, class: &str) -> gtk::Label {
    let label = gtk::Label::new(Some(text));
    label.set_xalign(0.);
    label.set_wrap(true);
    label.set_wrap_mode(gtk::pango::WrapMode::WordChar);
    label.set_max_width_chars(1);
    label.set_hexpand(true);
    label.add_css_class(class);
    label
}

pub struct Panel {
    pub window: gtk::Window,
    pub entry: gtk::Entry,
    pub submit: gtk::Button,
    pub cancel: gtk::Button,
    pub account: gtk::DropDown,
    question: gtk::Label,
    status: gtk::Label,
    badge: Option<gio::OwnerId>,
    theme: gtk::CssProvider,
}

impl Panel {
    pub fn new(monitor: &gdk::Monitor, message: &str, details: &str, users: &[String]) -> Self {
        let window = gtk::Window::new();
        window.init_layer_shell();
        window.set_namespace(Some("vigil-auth"));
        window.set_monitor(Some(monitor));
        window.set_layer(Layer::Overlay);
        window.set_keyboard_mode(KeyboardMode::Exclusive);
        window.set_anchor(Edge::Top, true);
        window.set_anchor(Edge::Right, true);
        // Keep the same position while Vigil restarts or the bar is hidden.
        window.set_exclusive_zone(-1);
        window.set_margin(Edge::Top, 44);
        window.set_default_size(400.min(monitor.geometry().width()), -1);
        window.add_css_class("vigil-auth");

        let theme = gtk::CssProvider::new();
        let config = glib::user_config_dir().join("vigil");
        let colors = std::fs::read_to_string(config.join("colors.css")).unwrap_or_default();
        let style = std::fs::read_to_string(config.join("auth.css")).unwrap_or_default();
        theme.load_from_string(&format!(
            "{}\n{colors}\n{style}",
            include_str!("fallback.css")
        ));
        gtk::style_context_add_provider_for_display(
            &monitor.display(),
            &theme,
            gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );

        let root = gtk::Box::new(gtk::Orientation::Vertical, 0);
        root.add_css_class("auth-panel");
        window.set_child(Some(&root));
        let header = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        header.add_css_class("auth-heading");
        header.append(&gtk::Image::from_icon_name("security-high-symbolic"));
        header.append(&label("Authentication", "title-text"));
        let account =
            gtk::DropDown::from_strings(&users.iter().map(String::as_str).collect::<Vec<_>>());
        if users.len() == 1 {
            let name = gtk::Label::new(Some(&users[0]));
            name.set_max_width_chars(20);
            name.set_ellipsize(gtk::pango::EllipsizeMode::End);
            name.add_css_class("auth-aux");
            header.append(&name);
        } else {
            header.append(&account);
        }
        root.append(&header);
        let body = gtk::Box::new(gtk::Orientation::Vertical, 8);
        body.add_css_class("auth-body");
        let context = gtk::Box::new(gtk::Orientation::Vertical, 8);
        context.append(&label(message, "auth-message"));
        let detail = label(details, "auth-aux");
        detail.set_visible(false);
        context.append(&detail);
        let scroll = gtk::ScrolledWindow::builder()
            .hscrollbar_policy(gtk::PolicyType::Never)
            .propagate_natural_height(true)
            .max_content_height((monitor.geometry().height() - 320).clamp(64, 280))
            .child(&context)
            .build();
        body.append(&scroll);
        let status = label("", "auth-status");
        status.set_visible(false);
        body.append(&status);
        let question = label("", "auth-aux");
        question.set_margin_top(8);
        body.append(&question);
        let entry = gtk::Entry::with_buffer(&gtk::PasswordEntryBuffer::new());
        entry.set_enable_undo(false);
        entry.set_visibility(false);
        entry.set_input_hints(gtk::InputHints::PRIVATE | gtk::InputHints::NO_SPELLCHECK);
        entry.set_sensitive(false);
        entry.add_css_class("auth-entry");
        entry.set_icon_from_icon_name(
            gtk::EntryIconPosition::Primary,
            Some("system-lock-screen-symbolic"),
        );
        entry.set_icon_activatable(gtk::EntryIconPosition::Primary, false);
        body.append(&entry);
        root.append(&body);

        let footer = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        footer.add_css_class("auth-footer");
        let toggle = gtk::ToggleButton::new();
        let detail_row = gtk::Box::new(gtk::Orientation::Horizontal, 4);
        let arrow = gtk::Image::from_icon_name("pan-end-symbolic");
        detail_row.append(&arrow);
        detail_row.append(&gtk::Label::new(Some("Details")));
        toggle.set_child(Some(&detail_row));
        toggle.add_css_class("details");
        toggle.connect_toggled(move |b| {
            detail.set_visible(b.is_active());
            arrow.set_icon_name(Some(if b.is_active() {
                "pan-down-symbolic"
            } else {
                "pan-end-symbolic"
            }));
        });
        footer.append(&toggle);
        let spacer = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        spacer.set_hexpand(true);
        footer.append(&spacer);
        let cancel = gtk::Button::with_label("Cancel");
        footer.append(&cancel);
        let submit = gtk::Button::with_label("Authenticate");
        submit.set_sensitive(false);
        submit.add_css_class("submit");
        footer.append(&submit);
        root.append(&footer);
        let badge = monitor.connector().and_then(|output| {
            let name = format!("org.vigil.Auth.Output_{output}");
            gio::dbus_is_name(&name).then(|| {
                gio::bus_own_name(
                    gio::BusType::Session,
                    &name,
                    gio::BusNameOwnerFlags::DO_NOT_QUEUE,
                    |_, _| {},
                    |_, _| {},
                    |_, _| {},
                )
            })
        });
        Self {
            window,
            entry,
            submit,
            cancel,
            account,
            question,
            status,
            badge,
            theme,
        }
    }

    pub fn ask(&self, prompt: &str, echo: bool) {
        self.entry.set_text("");
        self.entry.set_visibility(echo);
        self.entry.set_input_purpose(if echo {
            gtk::InputPurpose::FreeForm
        } else {
            gtk::InputPurpose::Password
        });
        let question = prompt.trim().trim_end_matches(':');
        self.question.set_label(question);
        self.entry
            .update_property(&[gtk::accessible::Property::Label(question)]);
        self.submit.set_label("Authenticate");
        self.entry.set_sensitive(true);
        self.submit.set_sensitive(true);
        self.entry.grab_focus();
    }

    pub fn status(&self, message: &str, error: bool) {
        self.status.set_label(message);
        self.status.set_visible(!message.is_empty());
        if error {
            self.status.add_css_class("error");
        } else {
            self.status.remove_css_class("error");
        }
    }
}

impl Drop for Panel {
    fn drop(&mut self) {
        if let Some(badge) = self.badge.take() {
            gio::bus_unown_name(badge);
        }
        gtk::style_context_remove_provider_for_display(
            &WidgetExt::display(&self.window),
            &self.theme,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    #[ignore = "requires a Wayland display and a private session bus"]
    fn conversation_clears_previous_answer_before_echo_changes() {
        gtk::init().unwrap();
        let panel = Panel::new(
            &monitor().expect("display"),
            "Test request",
            "test.action",
            &["first".into(), "second".into()],
        );
        assert!(!panel.submit.is_sensitive());
        assert_eq!(panel.account.selected(), 0);
        panel.ask("Password: ", false);
        assert!(panel.submit.is_sensitive());
        assert_eq!(panel.question.label(), "Password");
        assert!(!panel.entry.property::<bool>("visibility"));
        assert!(!panel.entry.property::<bool>("enable-undo"));
        panel.entry.set_text("fixture");
        panel.ask("Name:", true);
        assert!(panel.entry.text().is_empty());
        assert!(panel.entry.property::<bool>("visibility"));
        panel.ask("PIN:", false);
        assert!(!panel.entry.property::<bool>("visibility"));
        panel.window.destroy();
    }

    #[test]
    fn selects_active_monitor() {
        assert_eq!(
            parse_output(
                false,
                br#"[{"name":"DP-3","focused":false},{"name":"eDP-1","focused":true}]"#
            )
            .as_deref(),
            Some("eDP-1")
        );
        assert_eq!(
            parse_output(true, br#"{"name":"HDMI-A-1"}"#).as_deref(),
            Some("HDMI-A-1")
        );
        assert_eq!(parse_output(true, b"null"), None);
        assert_eq!(parse_output(false, b"unavailable"), None);
    }
}
