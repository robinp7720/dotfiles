use crate::{
    auth::{self, Action, Event},
    config::{Config, State},
    motion::{self, MotionBin},
    session::{self, Session},
    shell::{self, RAIL_HEIGHT, Wallpapers},
};
use gtk4::{self as gtk, gdk, glib, prelude::*};
use gtk4_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use std::{
    cell::{Cell, RefCell},
    fs,
    rc::Rc,
    sync::mpsc,
};

/// Width of the Vigil Auth panel.
const PANEL_WIDTH: i32 = 384;

#[derive(Clone, Copy, PartialEq)]
enum Phase {
    Idle,
    Busy,
    Starting,
    Secret,
    Visible,
    Complete,
}
struct Ui {
    app: gtk::Application,
    config: Config,
    preview: bool,
    sessions: Vec<Session>,
    state: RefCell<State>,
    user_names: Vec<String>,
    account: gtk::DropDown,
    username: gtk::Entry,
    session: gtk::DropDown,
    prompt: gtk::Label,
    secret: gtk::Entry,
    visible: gtk::Entry,
    status: gtk::Label,
    submit: gtk::Button,
    cancel: gtk::Button,
    spinner: gtk::Spinner,
    power: gtk::Box,
    confirmation: gtk::Revealer,
    dismiss: gtk::Button,
    panel: gtk::Box,
    phase: Cell<Phase>,
    cancelling: Cell<bool>,
    power_busy: Cell<bool>,
    notice: RefCell<String>,
    retry_error: RefCell<Option<String>>,
    tx: mpsc::Sender<Action>,
    window: gtk::ApplicationWindow,
    backgrounds: RefCell<Vec<gtk::ApplicationWindow>>,
    wallpapers: Wallpapers,
    monitor_handlers: RefCell<Vec<(gdk::Monitor, glib::SignalHandlerId)>>,
    entrance: MotionBin,
    response_motion: MotionBin,
    submit_motion: MotionBin,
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
fn box_(orientation: gtk::Orientation, spacing: i32) -> gtk::Box {
    gtk::Box::new(orientation, spacing)
}
/// Like Vigil Auth, keep answers in a password buffer outside swappable memory.
fn secret_entry() -> gtk::Entry {
    let entry = gtk::Entry::with_buffer(&gtk::PasswordEntryBuffer::new());
    entry.set_enable_undo(false);
    entry.set_visibility(false);
    entry.set_input_purpose(gtk::InputPurpose::Password);
    entry.set_input_hints(gtk::InputHints::PRIVATE | gtk::InputHints::NO_SPELLCHECK);
    entry.add_css_class("auth-entry");
    entry.set_icon_from_icon_name(
        gtk::EntryIconPosition::Primary,
        Some("system-lock-screen-symbolic"),
    );
    entry.set_icon_activatable(gtk::EntryIconPosition::Primary, false);
    let peek = gtk::EntryIconPosition::Secondary;
    entry.connect_visibility_notify(move |entry| {
        let visible = entry.property::<bool>("visibility");
        entry.set_icon_from_icon_name(
            peek,
            Some(if visible {
                "view-conceal-symbolic"
            } else {
                "view-reveal-symbolic"
            }),
        );
        entry.set_icon_tooltip_text(
            peek,
            Some(if visible {
                "Hide password"
            } else {
                "Show password"
            }),
        );
    });
    entry.notify("visibility");
    entry.connect_icon_press(move |entry, position| {
        if position == peek {
            entry.set_visibility(!entry.property::<bool>("visibility"));
        }
    });
    entry
}
impl Ui {
    fn user(&self) -> String {
        self.user_names
            .get(self.account.selected() as usize)
            .cloned()
            .unwrap_or_else(|| self.username.text().trim().to_string())
    }
    fn clear(&self) {
        self.secret.set_text("");
        self.secret.set_visibility(false);
        self.visible.set_text("");
    }
    fn message(&self, message: &str, error: bool) {
        self.status.set_label(message);
        if error {
            self.status.add_css_class("error");
        } else {
            self.status.remove_css_class("error");
        }
    }
    fn phase(&self, phase: Phase) {
        self.phase.set(phase);
        let busy = matches!(phase, Phase::Busy | Phase::Starting);
        let complete = phase == Phase::Complete;
        self.account.set_sensitive(!busy && !complete);
        self.session.set_sensitive(!busy && !complete);
        self.username.set_sensitive(!busy && !complete);
        self.secret.set_sensitive(!busy);
        self.visible.set_sensitive(!busy);
        self.submit
            .set_sensitive(!busy && !complete && !self.sessions.is_empty());
        self.cancel.set_sensitive(
            !complete
                && phase != Phase::Starting
                && !self.cancelling.get()
                && !self.power_busy.get(),
        );
        self.power.set_sensitive(!busy && !complete);
        self.confirmation.set_sensitive(!busy && !complete);
        self.spinner.set_spinning(busy && !motion::reduced_motion());
        self.spinner.set_visible(busy);
        // A one-time code may be followed by more questions.
        self.submit.set_label(if phase == Phase::Visible {
            "Continue"
        } else {
            "Sign in"
        });
        // Keep the answered field after success; the panel fades at its size.
        if !busy && !complete {
            self.secret.set_visible(phase == Phase::Secret);
            self.visible.set_visible(phase == Phase::Visible);
            self.prompt
                .set_visible(matches!(phase, Phase::Secret | Phase::Visible));
        }
    }
    fn send(&self, action: Action) {
        self.phase(Phase::Busy);
        if self.tx.send(action).is_err() {
            self.phase(Phase::Idle);
            self.message("Authentication service stopped. Restart the greeter.", true);
        }
    }
    fn begin(&self) {
        if matches!(self.phase.get(), Phase::Busy | Phase::Starting) || self.sessions.is_empty() {
            return;
        }
        let user = self.user();
        if user.is_empty() {
            self.message("Enter your username.", false);
            self.username.grab_focus();
            return;
        }
        self.clear();
        self.notice.borrow_mut().clear();
        self.retry_error.borrow_mut().take();
        self.message("Connecting…", false);
        self.send(Action::Begin(user));
    }
    fn submit(&self) {
        match self.phase.get() {
            Phase::Idle => self.begin(),
            Phase::Secret | Phase::Visible => {
                let answer = if self.phase.get() == Phase::Secret {
                    self.secret.text().to_string()
                } else {
                    self.visible.text().to_string()
                };
                self.submit_motion.activate();
                self.clear();
                self.notice.borrow_mut().clear();
                self.retry_error.borrow_mut().take();
                self.message("Authenticating…", false);
                self.send(Action::Answer(answer));
            }
            _ => (),
        }
    }
    fn cancel(&self) {
        if self.power_busy.get()
            || matches!(self.phase.get(), Phase::Starting | Phase::Complete)
            || self.cancelling.replace(true)
        {
            return;
        }
        self.clear();
        self.message("Cancelling…", false);
        self.send(Action::Cancel);
    }
    fn changed_user(&self) {
        self.clear();
        let other = self.account.selected() as usize >= self.user_names.len();
        self.username.set_visible(other);
        let state = self.state.borrow();
        if let Some(index) = session::selected(
            &self.sessions,
            state.sessions.get(&self.user()).map(String::as_str),
            &self.config.initial_session,
        ) {
            self.session.set_selected(index as u32);
        }
        drop(state);
        if other {
            self.cancel();
        } else {
            self.begin();
        }
    }
    fn event(&self, event: Event) {
        if self.cancelling.get() && !matches!(event, Event::Cancelled | Event::Failed(_)) {
            return;
        }
        match event {
            Event::Prompt { secret, message } => {
                self.prompt.set_label(message.trim_end_matches(':'));
                self.clear();
                self.phase(if secret {
                    Phase::Secret
                } else {
                    Phase::Visible
                });
                self.prompt_status();
                if self.retry_error.borrow().is_none() {
                    self.response_motion.prompt();
                }
                if secret {
                    self.secret.grab_focus();
                } else {
                    self.visible.grab_focus();
                }
            }
            Event::Notice(message) => {
                self.notice.replace(message.clone());
                self.prompt_status();
            }
            Event::Ready => {
                let Some(session) = self.sessions.get(self.session.selected() as usize) else {
                    self.message("No desktop session is available.", true);
                    self.cancel();
                    return;
                };
                self.message("Starting your session…", false);
                self.send(Action::Launch {
                    cmd: session.command(),
                    env: session.environment(),
                });
                self.phase(Phase::Starting);
            }
            Event::Started => {
                self.clear();
                self.phase(Phase::Complete);
                self.submit.set_icon_name("object-select-symbolic");
                self.submit
                    .update_property(&[gtk::accessible::Property::Label("Signed in")]);
                self.entrance.success();
                if self.preview {
                    self.message(
                        "Preview complete — no session was started. Close the preview to finish.",
                        false,
                    );
                    crate::transition::greeter(&self.app, &self.config.wallpaper, true);
                    return;
                }
                let user = self.user();
                let mut state = self.state.borrow_mut();
                state.user = user.clone();
                if let Some(session) = self.sessions.get(self.session.selected() as usize) {
                    state.sessions.insert(user, session.id.clone());
                }
                if let Err(error) = state.save(&self.config.state) {
                    eprintln!("Could not remember session: {error}");
                }
                crate::transition::greeter(&self.app, &self.config.wallpaper, false);
            }
            Event::Cancelled => {
                self.cancelling.set(false);
                self.retry_error.borrow_mut().take();
                self.clear();
                self.phase(Phase::Idle);
                self.message("", false);
                if WidgetExt::is_visible(&self.username) {
                    self.username.grab_focus();
                } else {
                    self.submit.grab_focus();
                }
            }
            Event::Rejected(message) => {
                self.phase(Phase::Idle);
                self.begin();
                self.retry_error.replace(Some(message.clone()));
                self.message(&message, true);
                self.response_motion.reject();
            }
            Event::Failed(message) => {
                self.cancelling.set(false);
                self.clear();
                self.phase(Phase::Idle);
                self.message(&message, true);
                self.submit.grab_focus();
            }
        }
    }
    fn prompt_status(&self) {
        let error = self.retry_error.borrow();
        let notice = self.notice.borrow();
        if let Some(error) = error.as_ref() {
            let message = if notice.is_empty() {
                error.clone()
            } else {
                format!("{error}\n{notice}")
            };
            self.message(&message, true);
        } else {
            self.message(&notice, false);
        }
    }
    fn resize_panel(&self) {
        if let Some(monitor) = self.window.monitor() {
            self.panel
                .set_width_request(monitor.geometry().width().min(PANEL_WIDTH));
        }
    }
    fn close_confirmation(&self) {
        self.confirmation.set_reveal_child(false);
        if let Some(wrapper) = self.power.first_child()
            && let Some(button) = wrapper.first_child()
        {
            button.grab_focus();
        }
    }
    fn monitors(self: &Rc<Self>) {
        for (monitor, handler) in self.monitor_handlers.borrow_mut().drain(..) {
            monitor.disconnect(handler);
        }
        let display = gdk::Display::default().unwrap();
        let mut monitors: Vec<gdk::Monitor> = display
            .monitors()
            .iter::<gdk::Monitor>()
            .filter_map(Result::ok)
            .filter(|m| m.is_valid())
            .collect();
        monitors.sort_by_key(|m| m.connector().map(|s| s.to_string()).unwrap_or_default());
        let selected = monitors
            .iter()
            .find(|m| m.connector().as_deref() == Some(&self.config.preferred_output))
            .or(monitors.first());
        // Build replacement surfaces before releasing the old ones.
        let mut backgrounds = Vec::new();
        for monitor in &monitors {
            let weak = Rc::downgrade(self);
            let handler = monitor.connect_geometry_notify(move |_| {
                if let Some(ui) = weak.upgrade() {
                    ui.resize_panel();
                }
            });
            self.monitor_handlers
                .borrow_mut()
                .push((monitor.clone(), handler));
            let window = gtk::ApplicationWindow::builder()
                .application(&self.app)
                .title("Greeter wallpaper")
                .build();
            window.add_css_class("greeter-background");
            window.init_layer_shell();
            window.set_namespace(Some("shell-greeter-background"));
            window.set_layer(Layer::Background);
            window.set_keyboard_mode(KeyboardMode::None);
            window.set_monitor(Some(monitor));
            for edge in [Edge::Top, Edge::Bottom, Edge::Left, Edge::Right] {
                window.set_anchor(edge, true);
            }
            // Every output keeps a rail, as in the session. The sign-in window
            // draws its own over the one on its output.
            let rail = shell::rail();
            rail.set_end_widget(Some(&shell::clock()));
            let content = gtk::Overlay::new();
            content.set_child(Some(&gtk::Box::new(gtk::Orientation::Vertical, 0)));
            if let Some(picture) = self.wallpapers.picture(monitor) {
                content.add_overlay(&picture);
            }
            content.add_overlay(&rail);
            window.set_child(Some(&content));
            window.present();
            backgrounds.push(window);
        }
        if let Some(monitor) = selected {
            self.window.set_monitor(Some(monitor));
            self.resize_panel();
            self.window.present();
            match self.phase.get() {
                Phase::Secret => {
                    self.secret.grab_focus();
                }
                Phase::Visible => {
                    self.visible.grab_focus();
                }
                _ => (),
            }
        } else {
            self.window.set_visible(false);
        }
        for old in self.backgrounds.replace(backgrounds) {
            old.close();
        }
    }
}

pub fn start(app: &gtk::Application, config: Config, sessions: Vec<Session>, preview: bool) {
    build(app, config, sessions, preview);
}

fn build(
    app: &gtk::Application,
    config: Config,
    sessions: Vec<Session>,
    preview: bool,
) -> Option<Rc<Ui>> {
    let display = gdk::Display::default().expect("A Wayland display is required");
    if !gtk4_layer_shell::is_supported() {
        eprintln!("The compositor must support Wayland layer shell");
        app.quit();
        return None;
    }
    shell::install_css(&display, &config.theme);
    let window = gtk::ApplicationWindow::builder()
        .application(app)
        .title("Sign in")
        .build();
    window.add_css_class("greeter-panel");
    window.init_layer_shell();
    window.set_namespace(Some("shell-greeter"));
    window.set_layer(Layer::Overlay);
    window.set_keyboard_mode(KeyboardMode::Exclusive);
    window.set_exclusive_zone(-1);
    for edge in [Edge::Top, Edge::Bottom, Edge::Left, Edge::Right] {
        window.set_anchor(edge, true);
    }
    let panel = box_(gtk::Orientation::Vertical, 0);
    panel.add_css_class("auth-panel");
    let form = box_(gtk::Orientation::Vertical, 12);
    form.add_css_class("auth-body");
    panel.append(&form);
    let badge = gtk::Image::from_icon_name("avatar-default-symbolic");
    badge.set_pixel_size(36);
    badge.add_css_class("auth-shield");
    badge.set_margin_bottom(4);
    form.append(&badge);
    form.append(&label("Sign in", "auth-message"));
    let user_names = session::users();
    let state = if preview {
        State::default()
    } else {
        State::load(&config.state)
    };
    let names: Vec<&str> = user_names
        .iter()
        .map(String::as_str)
        .chain(std::iter::once("Other user…"))
        .collect();
    let account = gtk::DropDown::from_strings(&names);
    account.set_tooltip_text(Some("Account"));
    account.set_selected(
        user_names
            .iter()
            .position(|u| u == &state.user)
            .unwrap_or(0) as u32,
    );
    account.add_css_class("account");
    account.set_halign(gtk::Align::Center);
    form.append(&account);
    let username = gtk::Entry::builder().placeholder_text("Username").build();
    username.add_css_class("auth-entry");
    username.set_visible(user_names.is_empty());
    username.update_property(&[gtk::accessible::Property::Label("Username")]);
    form.append(&username);
    let response = box_(gtk::Orientation::Vertical, 12);
    let prompt = label("Password", "auth-aux");
    response.append(&prompt);
    let secret = secret_entry();
    secret.update_property(&[gtk::accessible::Property::Label("Authentication response")]);
    response.append(&secret);
    let visible = gtk::Entry::new();
    visible.add_css_class("auth-entry");
    visible.update_property(&[gtk::accessible::Property::Label("Authentication response")]);
    response.append(&visible);
    let response_motion = MotionBin::new(&response);
    form.append(&response_motion);
    let caps = label("Caps Lock is on", "auth-status");
    caps.add_css_class("warning");
    caps.set_visible(false);
    if let Some(keyboard) = display.default_seat().and_then(|seat| seat.keyboard()) {
        caps.set_visible(keyboard.is_caps_locked());
        let caps = caps.clone();
        keyboard.connect_caps_lock_state_notify(move |keyboard| {
            caps.set_visible(keyboard.is_caps_locked())
        });
    }
    form.append(&caps);
    let actions = box_(gtk::Orientation::Horizontal, 8);
    actions.set_homogeneous(true);
    actions.set_margin_top(4);
    let submit = gtk::Button::with_label("Sign in");
    submit.add_css_class("submit");
    let cancel = gtk::Button::with_label("Cancel");
    let submit_motion = MotionBin::button(&submit);
    actions.append(&MotionBin::button(&cancel));
    actions.append(&submit_motion);
    form.append(&actions);
    // Always present, so progress messages do not move the centered panel.
    let feedback = box_(gtk::Orientation::Horizontal, 8);
    feedback.add_css_class("auth-feedback");
    let spinner = gtk::Spinner::new();
    spinner.set_valign(gtk::Align::Start);
    let status = label("", "auth-status");
    status.set_lines(4);
    status.set_accessible_role(gtk::AccessibleRole::Status);
    feedback.append(&spinner);
    feedback.append(&status);
    form.append(&feedback);
    if preview {
        form.append(&label(
            "Preview. Authentication and power actions are simulated.",
            "preview",
        ));
    }
    let entrance = MotionBin::new(&panel);
    entrance.set_halign(gtk::Align::Center);
    entrance.set_valign(gtk::Align::Center);
    // Balance the rail with a matching lower inset; scroll on short outputs.
    let viewport = gtk::ScrolledWindow::builder()
        .margin_top(RAIL_HEIGHT)
        .margin_bottom(RAIL_HEIGHT)
        .hscrollbar_policy(gtk::PolicyType::Never)
        .child(&entrance)
        .build();

    // The rail carries what belongs to the machine rather than the account.
    let rail = shell::rail();
    let session_names: Vec<String> = sessions
        .iter()
        .map(|s| format!("{}{}", s.name, if s.x11 { " · X11" } else { "" }))
        .collect();
    let choices: Vec<&str> = session_names.iter().map(String::as_str).collect();
    let session = gtk::DropDown::from_strings(&choices);
    session.set_tooltip_text(Some("Desktop session"));
    session.set_enable_search(true);
    let user = user_names
        .get(account.selected() as usize)
        .map(String::as_str)
        .unwrap_or("");
    if let Some(index) = session::selected(
        &sessions,
        state.sessions.get(user).map(String::as_str),
        &config.initial_session,
    ) {
        session.set_selected(index as u32);
    }
    rail.set_start_widget(Some(&session));
    let date = shell::time_label("%A, %-e %B");
    date.add_css_class("rail-date");
    rail.set_center_widget(Some(&date));
    let power = box_(gtk::Orientation::Horizontal, 4);
    let status_items = box_(gtk::Orientation::Horizontal, 0);
    status_items.append(&power);
    status_items.append(&shell::clock());
    rail.set_end_widget(Some(&status_items));

    let question = box_(gtk::Orientation::Vertical, 12);
    question.add_css_class("auth-body");
    let confirm_text = label("", "auth-question");
    let confirm_actions = box_(gtk::Orientation::Horizontal, 8);
    confirm_actions.set_homogeneous(true);
    let confirm = gtk::Button::with_label("Confirm");
    confirm.add_css_class("destructive");
    let dismiss = gtk::Button::with_label("Cancel");
    confirm_actions.append(&MotionBin::button(&dismiss));
    confirm_actions.append(&MotionBin::button(&confirm));
    question.append(&confirm_text);
    question.append(&confirm_actions);
    let question_panel = box_(gtk::Orientation::Vertical, 0);
    question_panel.add_css_class("auth-panel");
    question_panel.add_css_class("power-confirmation");
    question_panel.set_width_request(300);
    question_panel.append(&question);
    let confirmation = gtk::Revealer::builder()
        .transition_type(gtk::RevealerTransitionType::SlideDown)
        .transition_duration(160)
        .halign(gtk::Align::End)
        .valign(gtk::Align::Start)
        .margin_top(RAIL_HEIGHT)
        .child(&question_panel)
        .build();
    let content = gtk::Overlay::new();
    content.set_child(Some(&viewport));
    content.add_overlay(&rail);
    content.add_overlay(&confirmation);
    window.set_child(Some(&content));
    let socket = std::env::var_os("GREETD_SOCK").map(Into::into);
    let (tx, events) = auth::worker(socket, preview);
    let ui = Rc::new(Ui {
        app: app.clone(),
        wallpapers: Wallpapers::new(&config.wallpaper),
        config,
        preview,
        sessions,
        state: RefCell::new(state),
        user_names,
        account,
        username,
        session,
        prompt,
        secret,
        visible,
        status,
        submit,
        cancel,
        spinner,
        power,
        confirmation,
        dismiss,
        panel,
        phase: Cell::new(Phase::Idle),
        cancelling: Cell::new(false),
        power_busy: Cell::new(false),
        notice: RefCell::new(String::new()),
        retry_error: RefCell::new(None),
        tx,
        window,
        backgrounds: RefCell::new(Vec::new()),
        monitor_handlers: RefCell::new(Vec::new()),
        entrance,
        response_motion,
        submit_motion,
    });
    for (title, icon, action) in [
        ("Suspend", "weather-clear-night-symbolic", "suspend"),
        ("Restart", "system-reboot-symbolic", "reboot"),
        ("Shut down", "system-shutdown-symbolic", "poweroff"),
    ] {
        let button = gtk::Button::from_icon_name(icon);
        button.set_tooltip_text(Some(title));
        button.update_property(&[gtk::accessible::Property::Label(title)]);
        ui.power.append(&MotionBin::button(&button));
        let weak = Rc::downgrade(&ui);
        let confirm_text = confirm_text.clone();
        let confirm = confirm.clone();
        button.connect_clicked(move |_| {
            let Some(ui) = weak.upgrade() else { return };
            ui.clear();
            if action == "suspend" {
                ui.confirmation.set_reveal_child(false);
                run_power(&ui, action);
                return;
            }
            confirm_text.set_label(&format!("{title} this computer?"));
            confirm.set_label(title);
            ui.confirmation.set_widget_name(action);
            ui.confirmation.set_reveal_child(true);
            // Focus cancellation by default, so a repeated Enter cannot confirm.
            // Wait until the newly revealed row has been allocated.
            glib::timeout_add_local_once(std::time::Duration::from_millis(40), move || {
                if ui.confirmation.reveals_child() {
                    ui.dismiss.grab_focus();
                }
            });
        });
    }
    let weak = Rc::downgrade(&ui);
    confirm.connect_clicked(move |_| {
        if let Some(ui) = weak.upgrade() {
            let action = ui.confirmation.widget_name();
            ui.confirmation.set_reveal_child(false);
            run_power(&ui, &action);
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.dismiss.connect_clicked(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.close_confirmation();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.submit.connect_clicked(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.submit();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.secret.connect_activate(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.submit();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.visible.connect_activate(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.submit();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.username.connect_activate(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.begin();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.cancel.connect_clicked(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.cancel();
        }
    });
    let weak = Rc::downgrade(&ui);
    ui.account.connect_selected_notify(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.changed_user();
        }
    });
    let keys = gtk::EventControllerKey::new();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    keys.connect_modifiers(move |_, modifiers| {
        caps.set_visible(modifiers.contains(gdk::ModifierType::LOCK_MASK));
        glib::Propagation::Proceed
    });
    let weak = Rc::downgrade(&ui);
    keys.connect_key_pressed(move |_, key, _, _| {
        let Some(ui) = weak.upgrade() else {
            return glib::Propagation::Proceed;
        };
        ui.entrance.settle_entrance();
        if key == gdk::Key::Escape {
            if ui.confirmation.reveals_child() {
                ui.close_confirmation();
            } else {
                ui.cancel();
            }
            return glib::Propagation::Stop;
        }
        glib::Propagation::Proceed
    });
    ui.window.add_controller(keys);
    let clicks = gtk::GestureClick::new();
    clicks.set_propagation_phase(gtk::PropagationPhase::Capture);
    clicks.set_button(0);
    let weak = Rc::downgrade(&ui);
    clicks.connect_pressed(move |_, _, _, _| {
        if let Some(ui) = weak.upgrade() {
            ui.entrance.settle_entrance();
        }
    });
    ui.window.add_controller(clicks);
    if let Some(settings) = gtk::Settings::default() {
        let weak = Rc::downgrade(&ui);
        settings.connect_gtk_enable_animations_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                let busy = matches!(ui.phase.get(), Phase::Busy | Phase::Starting);
                ui.spinner.set_spinning(busy && !motion::reduced_motion());
            }
        });
    }
    let weak = Rc::downgrade(&ui);
    display.monitors().connect_items_changed(move |_, _, _, _| {
        if let Some(ui) = weak.upgrade() {
            ui.monitors();
        }
    });
    ui.phase(Phase::Idle);
    ui.entrance.entrance(0.0);
    if let Some(marker) = std::env::var_os("SHELL_GREETER_FRAME_MARKER") {
        // Report the first panel frame only. Missing presentation feedback must
        // never delay input or prevent the boot service's independent timeout.
        let first = Cell::new(None);
        let reported = Cell::new(false);
        let fade = !motion::reduced_motion();
        if fade {
            ui.window.set_opacity(0.12);
        }
        ui.window.add_tick_callback(move |window, clock| {
            let (frame, time) = first.get().unwrap_or_else(|| {
                let start = (clock.frame_counter(), clock.frame_time());
                first.set(Some(start));
                eprintln!("greeter: first GTK frame requested");
                start
            });
            let elapsed = clock.frame_time() - time;
            if fade {
                window.set_opacity(0.12 + 0.88 * (elapsed as f64 / 210000.0).clamp(0.0, 1.0));
            }
            if !reported.get()
                && clock.frame_counter() > frame
                && let Some(t) = clock
                    .timings(frame)
                    .map(|t| t.presentation_time())
                    .filter(|t| *t > 0)
            {
                reported.set(true);
                eprintln!("greeter: first GTK presentation at {t} us");
            }
            if elapsed >= 220000 || !fade && clock.frame_counter() > frame {
                window.set_opacity(1.0);
                if let Ok(file) = fs::File::create_new(&marker) {
                    drop(file);
                    eprintln!("greeter: login panel drawn");
                }
                return glib::ControlFlow::Break;
            }
            glib::ControlFlow::Continue
        });
    }
    ui.monitors();
    if ui.sessions.is_empty() {
        ui.message("No desktop sessions are installed.", true);
    } else {
        ui.begin();
    }
    let receiver_ui = ui.clone();
    glib::MainContext::default().spawn_local(async move {
        while let Ok(event) = events.recv().await {
            receiver_ui.event(event);
        }
    });
    Some(ui)
}
fn run_power(ui: &Rc<Ui>, action: &str) {
    if !["suspend", "reboot", "poweroff"].contains(&action) {
        return;
    }
    if ui.preview {
        ui.message(&format!("Preview: {action} was not executed."), false);
        return;
    }
    let previous_phase = ui.phase.get();
    ui.power_busy.set(true);
    ui.phase(Phase::Busy);
    ui.message("Requesting power action…", false);
    let action = action.to_string();
    let (tx, rx) = async_channel::bounded(1);
    std::thread::spawn(move || {
        let result = std::process::Command::new("systemctl")
            .args(["--no-ask-password", &action])
            .output();
        let message = match result {
            Ok(output) if output.status.success() => String::new(),
            Ok(output) => format!(
                "Power action failed: {}",
                String::from_utf8_lossy(&output.stderr).trim()
            ),
            Err(_) => "Could not request the power action.".into(),
        };
        let _ = tx.send_blocking(message);
    });
    let weak = Rc::downgrade(ui);
    glib::MainContext::default().spawn_local(async move {
        if let Ok(message) = rx.recv().await
            && let Some(ui) = weak.upgrade()
        {
            ui.power_busy.set(false);
            ui.phase(previous_phase);
            ui.message(&message, !message.is_empty());
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use gtk4::gio;
    use std::time::{Duration, Instant};

    #[test]
    #[ignore = "requires an explicitly isolated Wayland compositor"]
    fn animated_preview_interactions() {
        assert_eq!(
            std::env::var("WAYLAND_DISPLAY").unwrap(),
            std::env::var("GREETER_TEST_WAYLAND_DISPLAY").unwrap()
        );
        gtk::init().unwrap();
        let app = gtk::Application::builder()
            .application_id("me.robindecker.GreeterMotionTest")
            .flags(gio::ApplicationFlags::NON_UNIQUE)
            .build();
        app.register(None::<&gio::Cancellable>).unwrap();
        let temp = tempfile::tempdir().unwrap();
        std::fs::write(
            temp.path().join("test.desktop"),
            "[Desktop Entry]\nName=Motion test\nExec=/bin/true\n",
        )
        .unwrap();
        let config = Config {
            session_dirs: vec![temp.path().into()],
            state: temp.path().join("state.json"),
            ..Config::default()
        };
        let sessions = session::discover(&config.session_dirs);
        let ui = build(&app, config.clone(), sessions, true).unwrap();
        let advance = |ms| {
            let end = Instant::now() + Duration::from_millis(ms);
            while Instant::now() < end {
                while glib::MainContext::default().pending() {
                    glib::MainContext::default().iteration(false);
                }
                std::thread::sleep(Duration::from_millis(1));
            }
        };
        let focused = |widget: &gtk::Widget| {
            gtk::prelude::GtkWindowExt::focus(&ui.window)
                .is_some_and(|focus| focus == *widget || focus.is_ancestor(widget))
        };
        advance(100);
        assert!(ui.phase.get() == Phase::Secret);
        for _ in 0..2 {
            ui.secret.set_text("wrong");
            ui.submit();
            ui.submit(); // A repeated activation while busy must be ignored.
            advance(100);
            assert!(ui.phase.get() == Phase::Secret);
            assert!(ui.status.text().contains("Authentication failed"));
            assert!(ui.secret.text().is_empty());
            assert!(focused(ui.secret.upcast_ref()));
        }
        ui.secret.set_text("otp");
        ui.submit();
        advance(60);
        assert!(ui.phase.get() == Phase::Visible);
        assert!(focused(ui.visible.upcast_ref()));
        ui.cancel();
        advance(60);
        assert!(ui.phase.get() == Phase::Idle);
        ui.begin();
        advance(60);
        ui.secret.set_text("disconnect");
        ui.submit();
        advance(60);
        assert!(ui.phase.get() == Phase::Idle);
        assert!(ui.status.text().contains("disconnected"));
        assert!(ui.secret.text().is_empty());
        assert!(focused(ui.submit.upcast_ref()));
        // The animated wrappers must preserve default focus on the safe action.
        let restart = ui
            .power
            .first_child()
            .unwrap()
            .next_sibling()
            .unwrap()
            .first_child()
            .unwrap()
            .downcast::<gtk::Button>()
            .unwrap();
        for _ in 0..16 {
            if focused(restart.upcast_ref()) {
                break;
            }
            ui.window.child_focus(gtk::DirectionType::TabForward);
            advance(10);
        }
        assert!(
            focused(restart.upcast_ref()),
            "Tab traversal skipped the wrapped power buttons"
        );
        restart.emit_clicked();
        advance(100);
        let (confirmation, dismiss) = (ui.confirmation.clone(), ui.dismiss.clone());
        assert!(focused(dismiss.upcast_ref()));
        // Focus must already be set while the row slides in.
        advance(300);
        let bounds = dismiss.compute_bounds(&ui.window).unwrap();
        assert!(
            bounds.y() >= 0.0 && bounds.y() + bounds.height() <= ui.window.height() as f32,
            "Confirmation is outside the output: {bounds:?}"
        );
        if ui.window.height() < 600
            && let Ok(directory) = std::env::var("GREETER_TEST_ARTIFACT_DIR")
        {
            let path = std::path::Path::new(&directory).join("motion-scaled-confirmation.png");
            let monitor = ui.window.monitor().unwrap().connector().unwrap();
            assert!(
                std::process::Command::new("grim")
                    .args(["-s", "1", "-o", monitor.as_str()])
                    .arg(path)
                    .status()
                    .unwrap()
                    .success()
            );
        }
        dismiss.emit_clicked();
        advance(30);
        assert!(!confirmation.reveals_child());
        restart.emit_clicked();
        advance(60);
        assert!(
            std::process::Command::new("wtype")
                .args(["-k", "Escape"])
                .status()
                .unwrap()
                .success()
        );
        advance(60);
        assert!(
            !confirmation.reveals_child(),
            "Escape did not dismiss confirmation"
        );
        ui.begin();
        advance(60);
        ui.secret.set_text("success");
        ui.submit();
        advance(100);
        assert!(ui.phase.get() == Phase::Complete);
        assert_eq!(
            ui.submit.icon_name().as_deref(),
            Some("object-select-symbolic")
        );
        advance(750);
        assert!(!config.state.exists(), "Preview persisted a session");
        for window in app.windows() {
            window.close();
        }
        advance(30);
    }
}
