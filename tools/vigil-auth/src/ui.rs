use gtk4::{self as gtk, gdk, gio, glib, prelude::*};
use gtk4_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use serde_json::Value;
use std::process::Command;

const BAR_HEIGHT: i32 = 44;
const PANEL_WIDTH: i32 = 384;
// Match only our optional PAM selector. A normal challenge, including a
// hidden prompt with similar wording, must never get an automatic answer.
const METHOD_PROMPT: &str = "Use Howdy face recognition? [y/N]";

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
    label.set_xalign(0.5);
    label.set_justify(gtk::Justification::Center);
    label.set_wrap(true);
    label.set_wrap_mode(gtk::pango::WrapMode::WordChar);
    label.set_max_width_chars(1);
    label.set_hexpand(true);
    label.add_css_class(class);
    label
}

fn prompt_label(prompt: &str, user: Option<&str>) -> String {
    let prompt = prompt.trim().trim_end_matches(':');
    match (prompt, user) {
        ("Password", Some(name)) => format!("Password for {name}"),
        (_, Some(name)) => format!("{prompt} · {name}"),
        (_, None) => prompt.to_owned(),
    }
}

pub struct Panel {
    pub window: gtk::Window,
    pub entry: gtk::Entry,
    pub submit: gtk::Button,
    pub face: gtk::Button,
    pub cancel: gtk::Button,
    pub account: gtk::DropDown,
    single_user: Option<String>,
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
        for edge in [Edge::Top, Edge::Right, Edge::Bottom, Edge::Left] {
            window.set_anchor(edge, true);
        }
        // Keep the rail clear, even when Vigil is restarting.
        window.set_exclusive_zone(-1);
        window.set_margin(Edge::Top, BAR_HEIGHT);
        window.add_css_class("vigil-auth");

        let theme = gtk::CssProvider::new();
        let config = glib::user_config_dir().join("vigil");
        let colors = std::fs::read_to_string(config.join("colors.css")).unwrap_or_default();
        let style = std::fs::read_to_string(config.join("auth.css"))
            .unwrap_or_else(|_| include_str!("../../../bar/auth.css").to_owned());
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
        root.set_halign(gtk::Align::Center);
        root.set_valign(gtk::Align::Center);
        root.set_width_request(PANEL_WIDTH.min(monitor.geometry().width()));
        // Center the panel inside a full-height viewport so GTK measures
        // wrapped text at its final width. Balance the rail with a lower inset.
        let viewport = gtk::ScrolledWindow::builder()
            .margin_bottom(BAR_HEIGHT)
            .hscrollbar_policy(gtk::PolicyType::Never)
            .child(&root)
            .build();
        window.set_child(Some(&viewport));

        let body = gtk::Box::new(gtk::Orientation::Vertical, 12);
        body.add_css_class("auth-body");
        root.append(&body);
        let shield = gtk::Image::from_icon_name("security-high-symbolic");
        shield.set_pixel_size(36);
        shield.add_css_class("auth-shield");
        shield.set_margin_bottom(4);
        body.append(&shield);
        body.append(&label(message, "auth-message"));
        let account =
            gtk::DropDown::from_strings(&users.iter().map(String::as_str).collect::<Vec<_>>());
        let single_user = match users {
            [name] => Some(name.clone()),
            _ => {
                account.set_halign(gtk::Align::Center);
                body.append(&account);
                None
            }
        };
        let status = label("", "auth-status");
        status.set_visible(false);
        body.append(&status);
        let question = label("", "auth-aux");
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
        let face = gtk::Button::with_label("Use face");
        face.add_css_class("submit");
        face.set_visible(false);
        body.append(&face);

        let actions = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        actions.set_homogeneous(true);
        actions.set_margin_top(4);
        let cancel = gtk::Button::with_label("Cancel");
        actions.append(&cancel);
        let submit = gtk::Button::with_label("Authenticate");
        submit.set_sensitive(false);
        submit.add_css_class("submit");
        actions.append(&submit);
        body.append(&actions);

        let detail = label(details, "auth-details");
        detail.set_visible(false);
        detail.set_xalign(0.);
        detail.set_justify(gtk::Justification::Left);
        root.append(&detail);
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
        toggle.set_halign(gtk::Align::Center);
        body.append(&toggle);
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
            face,
            cancel,
            account,
            single_user,
            question,
            status,
            badge,
            theme,
        }
    }

    pub fn reset_method(&self) {
        self.face.set_visible(false);
        self.entry.set_visible(true);
        self.submit.add_css_class("submit");
        self.submit.set_label("Authenticate");
        self.question.set_label("");
    }

    pub fn choosing(&self) -> bool {
        self.face.get_visible() && self.face.is_sensitive()
    }

    pub fn method_selected(&self, face: bool) {
        self.face.set_sensitive(false);
        self.submit.set_sensitive(false);
        self.status(if face { "Looking for your face…" } else { "" }, false);
    }

    pub fn ask(&self, prompt: &str, echo: bool) {
        self.entry.set_text("");
        if echo && prompt.trim() == METHOD_PROMPT {
            self.entry.set_sensitive(false);
            self.entry.set_visible(false);
            self.question
                .set_label(self.single_user.as_deref().unwrap_or("Choose a method"));
            self.submit.remove_css_class("submit");
            self.submit.set_label("Use password");
            self.submit.set_sensitive(true);
            self.face.set_sensitive(true);
            self.face.set_visible(true);
            self.submit.grab_focus();
            return;
        }
        if self.face.get_visible() {
            self.status("", false);
            self.reset_method();
        }
        self.entry.set_visibility(echo);
        self.entry.set_input_purpose(if echo {
            gtk::InputPurpose::FreeForm
        } else {
            gtk::InputPurpose::Password
        });
        let question = prompt_label(prompt, self.single_user.as_deref());
        self.question.set_label(&question);
        self.entry
            .update_property(&[gtk::accessible::Property::Label(&question)]);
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

        let panel = Panel::new(
            &monitor().expect("display"),
            "Verify your identity to use a TPM passkey",
            "io.github.psanford.tpm-fido.verify",
            &["robin".into()],
        );
        panel.ask("Password:", false);
        assert_eq!(panel.question.label(), "Password for robin");
        assert_spotlight_layout(&panel);
        panel.ask(METHOD_PROMPT, false);
        assert!(!panel.choosing());
        panel.ask(METHOD_PROMPT, true);
        assert!(panel.choosing());
        assert!(!panel.entry.get_visible());
        assert_eq!(panel.submit.label().as_deref(), Some("Use password"));
        panel.method_selected(true);
        assert!(!panel.choosing());
        assert!(!panel.submit.is_sensitive());
        panel.ask("Password:", false);
        assert!(panel.entry.get_visible());
        assert!(!panel.face.get_visible());
        assert!(panel.submit.is_sensitive());
        assert!(!panel.entry.property::<bool>("visibility"));
        panel.window.destroy();
    }

    fn assert_spotlight_layout(panel: &Panel) {
        let viewport = panel.window.child().unwrap();
        let body = panel.entry.parent().unwrap();
        let root = body.parent().unwrap();
        let toggle = body
            .last_child()
            .unwrap()
            .downcast::<gtk::ToggleButton>()
            .unwrap();
        let mut height = 0.;
        for expanded in [false, true] {
            toggle.set_active(expanded);
            viewport.allocate(1280, 800 - BAR_HEIGHT, -1, None);
            let bounds = root.compute_bounds(&viewport).unwrap();
            assert_eq!(bounds.width(), PANEL_WIDTH as f32);
            assert!((bounds.x() + bounds.width() / 2. - 640.).abs() <= 1.);
            assert!((bounds.y() + bounds.height() / 2. + BAR_HEIGHT as f32 - 400.).abs() <= 1.);
            assert!(bounds.height() > height);
            height = bounds.height();
            let button = toggle.compute_bounds(&root).unwrap();
            assert!(button.y() + button.height() < height);
            assert_eq!(panel.submit.width(), panel.cancel.width());
        }
    }

    #[test]
    fn labels_the_account_without_replacing_custom_prompts() {
        assert_eq!(
            prompt_label("Password: ", Some("robin")),
            "Password for robin"
        );
        assert_eq!(prompt_label("PIN:", Some("robin")), "PIN · robin");
        assert_eq!(prompt_label("Passwort:", None), "Passwort");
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
