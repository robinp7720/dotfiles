use adw::prelude::*;
use anyhow::{Result, anyhow};
use gtk::{gdk, gio, glib};
use serde_json::{Map, Value};
use std::{
    cell::{Cell, RefCell},
    rc::{Rc, Weak},
    time::Duration,
};

use crate::{
    pages::{Owner, PAGES, TOOLS},
    rows::{Row, tool_row},
    setting::{State, insert},
    vigil,
};

/// Let a held spin button settle into one save.
const SAVE_DELAY: Duration = Duration::from_millis(300);

/// Rows belonging to one program, and the queue of changes to it.
struct Controller {
    owner: Owner,
    rows: RefCell<Vec<Row>>,
    pending: RefCell<Map<String, Value>>,
    timer: RefCell<Option<glib::SourceId>>,
    busy: Cell<bool>,
    /// A button press that arrived during another job.
    queued: RefCell<Option<Job>>,
    /// Shows values that this one also changes.
    follower: RefCell<Weak<Controller>>,
    banner: adw::Banner,
    toasts: adw::ToastOverlay,
}

type Job = Box<dyn FnOnce() -> Result<State> + Send>;

impl Controller {
    fn new(owner: Owner, banner: adw::Banner, toasts: adw::ToastOverlay) -> Rc<Self> {
        let controller = Rc::new(Self {
            owner,
            rows: RefCell::default(),
            pending: RefCell::default(),
            timer: RefCell::default(),
            busy: Cell::new(false),
            queued: RefCell::default(),
            follower: RefCell::default(),
            banner,
            toasts,
        });
        let weak = Rc::downgrade(&controller);
        controller.banner.connect_button_clicked(move |banner| {
            if let Some(controller) = weak.upgrade() {
                let reset = banner.button_label().as_deref() == Some(RESET);
                let job: Job = Box::new(if reset { vigil::reset } else { vigil::restart });
                if controller.busy.get() {
                    controller.queued.replace(Some(job));
                } else {
                    controller.run(job);
                }
            }
        });
        controller
    }

    fn add(self: &Rc<Self>, setting: &'static crate::setting::Setting) -> gtk::Widget {
        let weak = Rc::downgrade(self);
        let row = Row::new(setting, move |value| {
            if let Some(controller) = weak.upgrade() {
                insert(&mut controller.pending.borrow_mut(), setting.path, value);
                controller.schedule();
            }
        });
        row.widget.set_sensitive(false);
        let widget = row.widget.clone();
        self.rows.borrow_mut().push(row);
        widget
    }

    fn schedule(self: &Rc<Self>) {
        if let Some(timer) = self.timer.take() {
            timer.remove();
        }
        let controller = self.clone();
        self.timer
            .replace(Some(glib::timeout_add_local_once(SAVE_DELAY, move || {
                controller.timer.take();
                controller.save();
            })));
    }

    /// Changes made during a save wait for it, so they are never reordered.
    fn save(self: &Rc<Self>) {
        if self.busy.get() || self.pending.borrow().is_empty() {
            return;
        }
        let patch = self.pending.take();
        let owner = self.owner;
        self.run(Box::new(move || owner.save(patch)));
    }

    fn load(self: &Rc<Self>) {
        let owner = self.owner;
        self.run(Box::new(move || owner.load()));
    }

    fn run(self: &Rc<Self>, job: Job) {
        if self.busy.replace(true) {
            return;
        }
        let controller = self.clone();
        glib::spawn_future_local(async move {
            let result = gio::spawn_blocking(job)
                .await
                .unwrap_or_else(|_| Err(anyhow!("the settings worker stopped")));
            controller.busy.set(false);
            match result {
                Ok(state) => {
                    controller.show(&state);
                    if let Some(follower) = controller.follower.borrow().upgrade() {
                        follower.load();
                    }
                }
                Err(error) => {
                    controller.toast(&friendly(&format!("{error:#}")));
                    // Put the controls back to what is really saved.
                    controller.pending.borrow_mut().clear();
                    controller.refresh_after_error();
                }
            }
            let queued = controller.queued.take();
            if let Some(job) = queued {
                controller.run(job);
            } else if controller.timer.borrow().is_none() {
                controller.save();
            }
        });
    }

    fn refresh_after_error(self: &Rc<Self>) {
        let controller = self.clone();
        let owner = self.owner;
        glib::spawn_future_local(async move {
            let result = gio::spawn_blocking(move || owner.load()).await;
            match result {
                Ok(Ok(state)) => controller.show(&state),
                _ => controller.set_sensitive(false),
            }
        });
    }

    fn show(&self, state: &State) {
        self.set_sensitive(true);
        // Newer changes are on their way; do not overwrite what is on screen.
        if self.pending.borrow().is_empty() {
            for row in self.rows.borrow().iter() {
                row.update(state);
            }
        }
        if self.owner != Owner::Vigil {
            return;
        }
        let (title, button) = if let Some(error) = &state.error {
            (format!("Saved settings are ignored: {error}"), RESET)
        } else if state.reload_error.is_some() {
            (
                "Vigil is not responding. Changes apply once it restarts.".to_string(),
                "Restart",
            )
        } else {
            ("Restart Vigil to apply your changes".to_string(), "Restart")
        };
        self.banner.set_title(&title);
        self.banner.set_button_label(Some(button));
        self.banner.set_revealed(
            state.error.is_some()
                || state.reload_error.is_some()
                || !state.restart_required.is_empty(),
        );
    }

    fn set_sensitive(&self, sensitive: bool) {
        for row in self.rows.borrow().iter() {
            row.widget.set_sensitive(sensitive);
        }
    }

    fn toast(&self, message: &str) {
        let toast = adw::Toast::new(message);
        toast.set_use_markup(false);
        self.toasts.add_toast(toast);
    }
}

const RESET: &str = "Reset";

/// Name settings in an error the way their rows do.
fn friendly(error: &str) -> String {
    PAGES
        .iter()
        .flat_map(|page| page.groups)
        .flat_map(|group| group.settings)
        .filter_map(|setting| Some((setting.path.rsplit_once('.')?.1, setting)))
        // Words such as "enabled" are too common to replace.
        .filter(|(key, _)| key.contains('_'))
        .fold(error.to_string(), |text, (key, setting)| {
            text.replace(setting.path, setting.title)
                .replace(key, setting.title)
        })
}

pub fn build(application: &adw::Application) -> adw::ApplicationWindow {
    let toasts = adw::ToastOverlay::new();
    let banner = adw::Banner::new("");
    // Only Vigil can leave changes waiting for a restart.
    let controllers = Rc::new(Owner::ALL.map(|owner| {
        let banner = match owner {
            Owner::Vigil => banner.clone(),
            _ => adw::Banner::new(""),
        };
        Controller::new(owner, banner, toasts.clone())
    }));
    let controller = |owner: Owner| {
        controllers
            .iter()
            .find(|controller| controller.owner == owner)
            .expect("every owner has a controller")
    };
    // Reducing motion also switches window animations.
    if Owner::Hyprland.available() {
        controller(Owner::Motion)
            .follower
            .replace(Rc::downgrade(controller(Owner::Hyprland)));
    }

    let stack = gtk::Stack::new();
    let sidebar = gtk::ListBox::builder()
        .css_classes(["navigation-sidebar"])
        .build();
    for page in PAGES {
        let content = adw::PreferencesPage::new();
        for group in page.groups {
            let widget = adw::PreferencesGroup::builder()
                .title(group.title)
                .description(if group.owner.available() {
                    group.description
                } else {
                    "Available in a Hyprland session."
                })
                .build();
            for setting in group.settings {
                widget.add(&controller(group.owner).add(setting));
            }
            content.add(&widget);
        }
        add_page(&stack, &sidebar, page.title, page.icon, &content);
    }
    let tools = adw::PreferencesGroup::new();
    for row in TOOLS.iter().filter_map(tool_row) {
        tools.add(&row);
    }
    let more = adw::PreferencesPage::new();
    more.add(&tools);
    add_page(&stack, &sidebar, "More", "view-more-symbolic", &more);

    let sidebar_view = adw::ToolbarView::new();
    sidebar_view.add_top_bar(&adw::HeaderBar::new());
    sidebar_view.set_content(Some(
        &gtk::ScrolledWindow::builder()
            .hscrollbar_policy(gtk::PolicyType::Never)
            .child(&sidebar)
            .build(),
    ));
    let content_view = adw::ToolbarView::new();
    content_view.add_top_bar(&adw::HeaderBar::new());
    content_view.add_top_bar(&banner);
    content_view.set_content(Some(&stack));
    let content_page = adw::NavigationPage::new(&content_view, PAGES[0].title);
    let split = adw::NavigationSplitView::builder()
        .sidebar(&adw::NavigationPage::new(&sidebar_view, "Settings"))
        .content(&content_page)
        .min_sidebar_width(200.0)
        .build();
    {
        let (split, stack) = (split.clone(), stack.clone());
        sidebar.connect_row_activated(move |_, row| {
            let title = row.widget_name();
            stack.set_visible_child_name(&title);
            content_page.set_title(&title);
            split.set_show_content(true);
        });
    }
    sidebar.select_row(sidebar.row_at_index(0).as_ref());

    toasts.set_child(Some(&split));
    let window = adw::ApplicationWindow::builder()
        .application(application)
        .title("Desktop Settings")
        .default_width(860)
        .default_height(640)
        .width_request(340)
        .height_request(300)
        .content(&toasts)
        .build();
    let narrow = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        620.0,
        adw::LengthUnit::Sp,
    ));
    narrow.add_setter(&split, "collapsed", Some(&true.to_value()));
    window.add_breakpoint(narrow);

    let load_all = {
        let controllers = controllers.clone();
        move || {
            for controller in controllers.iter().filter(|c| c.owner.available()) {
                controller.load();
            }
        }
    };
    load_all();
    // Files can change behind an open window, so reread them on return.
    window.connect_is_active_notify(move |window| {
        if window.is_active() {
            load_all();
        }
    });
    window.connect_close_request(move |_| {
        for controller in controllers.iter() {
            // Do not lose a change made just before closing.
            if let Some(timer) = controller.timer.take() {
                timer.remove();
            }
            let patch = controller.pending.take();
            if !patch.is_empty()
                && let Err(error) = controller.owner.save(patch)
            {
                eprintln!("Could not save settings: {error:#}");
            }
        }
        glib::Propagation::Proceed
    });
    window
}

fn add_page(
    stack: &gtk::Stack,
    sidebar: &gtk::ListBox,
    title: &str,
    icon: &str,
    content: &adw::PreferencesPage,
) {
    stack.add_named(content, Some(title));
    let line = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    line.append(&gtk::Image::from_icon_name(icon));
    line.append(&gtk::Label::builder().label(title).xalign(0.0).build());
    let row = gtk::ListBoxRow::builder().child(&line).build();
    row.set_widget_name(title);
    sidebar.append(&row);
}

/// Follow the shell's generated palette, including later wallpaper changes.
pub fn load_style() {
    let Some(display) = gdk::Display::default() else {
        return;
    };
    let palette = gio::File::for_path(glib::user_config_dir().join("vigil/colors.css"));
    let provider = gtk::CssProvider::new();
    gtk::style_context_add_provider_for_display(
        &display,
        &provider,
        gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );
    let apply = {
        let (palette, provider) = (palette.clone(), provider.clone());
        move || {
            let shape = include_str!("shape.css");
            match palette.load_contents(gio::Cancellable::NONE) {
                Ok((colors, _)) => {
                    // The generated palette is always dark.
                    adw::StyleManager::default().set_color_scheme(adw::ColorScheme::ForceDark);
                    let colors = String::from_utf8_lossy(&colors);
                    provider.load_from_string(&format!(
                        "{colors}\n{}\n{shape}",
                        include_str!("colors.css")
                    ));
                }
                Err(_) => provider.load_from_string(shape),
            }
        }
    };
    apply();
    if let Ok(monitor) = palette.monitor_file(gio::FileMonitorFlags::NONE, gio::Cancellable::NONE) {
        monitor.connect_changed(move |_, _, _, event| {
            if event == gio::FileMonitorEvent::ChangesDoneHint {
                apply();
            }
        });
        // Watch for as long as the process runs.
        std::mem::forget(monitor);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn wait(condition: impl Fn() -> bool, what: &str) {
        let start = std::time::Instant::now();
        while !condition() {
            assert!(
                start.elapsed() < Duration::from_secs(8),
                "timed out: {what}"
            );
            // Redraws have a low priority, so drain everything that is ready.
            while glib::MainContext::default().iteration(false) {}
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    fn settle() {
        let start = std::time::Instant::now();
        wait(|| start.elapsed() > Duration::from_millis(600), "settle");
    }

    fn find<T: IsA<gtk::Widget>>(root: &gtk::Widget, title: &str) -> Option<T> {
        if let Some(found) = root.downcast_ref::<T>()
            && root.property_value("title").get::<String>().ok()? == title
        {
            return Some(found.clone());
        }
        std::iter::successors(root.first_child(), |child| child.next_sibling())
            .find_map(|child| find(&child, title))
    }

    fn capture(window: &adw::ApplicationWindow, name: &str) {
        let Some(directory) = std::env::var_os("SETTINGS_TEST_SHOTS") else {
            return;
        };
        settle();
        let (width, height) = (window.width(), window.height());
        let snapshot = gtk::Snapshot::new();
        gtk::WidgetPaintable::new(Some(window)).snapshot(&snapshot, width.into(), height.into());
        let texture = window
            .renderer()
            .unwrap()
            .render_texture(snapshot.to_node().unwrap(), None);
        texture
            .save_to_png(PathBuf::from(directory).join(format!("{name}.png")))
            .unwrap();
    }

    /// Needs a display and a private XDG_CONFIG_HOME holding vigil/config.toml and
    /// hypr/hypridle.defaults.conf, with `vigil` in PATH. See README.md.
    #[test]
    #[ignore]
    fn controls_save_reset_and_report_errors() {
        let config = glib::user_config_dir();
        assert!(
            config.starts_with(std::env::temp_dir()),
            "use a private config"
        );
        assert_eq!(std::env::var("GSETTINGS_BACKEND").unwrap(), "keyfile");
        let overrides = config.join("vigil/config.local.toml");
        let saved = || std::fs::read_to_string(&overrides).unwrap_or_default();
        adw::init().unwrap();
        load_style();
        let application = adw::Application::builder().build();
        application.register(gio::Cancellable::NONE).unwrap();
        let window = build(&application);
        window.present();
        let clock = window.frame_clock().unwrap();
        wait(|| clock.frame_counter() > 0, "the first frame");
        let root: gtk::Widget = window.clone().upcast();

        let suggestions: adw::SwitchRow = find(&root, "Show suggestions").unwrap();
        wait(|| suggestions.is_sensitive(), "settings to load");
        assert!(saved().is_empty(), "loading must not save anything");
        for title in PAGES.iter().map(|page| page.title).chain(["More"]) {
            open_page(&root, title);
            assert_eq!(find_stack(&root).visible_child_name().unwrap(), title);
            capture(&window, title);
        }

        // A delay between the listed ones is shown as it is, in order.
        let screen: adw::ComboRow = find(&root, "Turn off the screen").unwrap();
        wait(|| screen.is_sensitive(), "the idle delays to load");
        let model = screen.model().and_downcast::<gtk::StringList>().unwrap();
        let label = |index| model.string(index).unwrap();
        let selected = screen.selected();
        assert_eq!(label(selected), "6 min 20 s");
        assert_eq!(label(selected - 1), "5 min");
        assert_eq!(label(selected + 1), "10 min");
        assert_eq!(label(model.n_items() - 1), "Never");

        // Two quick changes become one save, and a list keeps its order.
        suggestions.set_active(!suggestions.is_active());
        let items: adw::ExpanderRow = find(&root, "Main monitor items").unwrap();
        items.set_expanded(true);
        let clock: adw::SwitchRow = find(items.upcast_ref(), "CPU and memory").unwrap();
        clock.set_active(true);
        wait(
            || saved().contains("suggestions") && saved().contains("resources"),
            "a save",
        );
        settle();
        open_page(&root, "Bar");
        capture(&window, "Bar changed");

        // An invalid combination is refused and the control returns.
        let before = saved();
        let low: adw::SpinRow = find(&root, "Low battery").unwrap();
        let value = low.value();
        low.set_value(2.0);
        wait(|| low.value() == value, "the refused value to return");
        assert_eq!(saved(), before);
        capture(&window, "Refused");

        // Moving keeps the focus, skips hidden items and stops at the ends.
        let button = |title: &str, label: &str| {
            let row: adw::SwitchRow = find(items.upcast_ref(), title).unwrap();
            button(row.upcast_ref(), label).unwrap()
        };
        let order = || {
            let toml = saved();
            let start = toml.find("full = [").unwrap();
            let list = &toml[start..start + toml[start..].find(']').unwrap()];
            list.split('"')
                .skip(1)
                .step_by(2)
                .map(String::from)
                .collect::<Vec<_>>()
        };
        let original = order();
        let at = |order: &[String], name| order.iter().position(|item| item == name).unwrap();
        open_page(&root, "Bar");
        assert!(!button("Clock", "Move later").is_sensitive());
        let up = button("Clock", "Move earlier");
        up.emit_clicked();
        assert!(up.has_focus(), "the pressed button keeps the focus");
        wait(
            || at(&order(), "clock") + 1 == at(&order(), "notifications"),
            "a move",
        );
        capture(&window, "Bar moved");
        button("Clock", "Move later").emit_clicked();
        wait(|| order() == original, "the move back");

        // Uses the private GSettings backend, so this session keeps its motion.
        let motion = || {
            let output = std::process::Command::new("gsettings")
                .args(["get", "org.gnome.desktop.interface", "enable-animations"])
                .output()
                .unwrap();
            String::from_utf8(output.stdout).unwrap().trim().to_string()
        };
        let reduce: adw::SwitchRow = find(&root, "Reduce motion").unwrap();
        wait(|| reduce.is_sensitive(), "the motion setting to load");
        let hyprland = config.join("hypr/settings.lua");
        for (active, animations) in [(true, "false"), (false, "true")] {
            reduce.set_active(active);
            wait(
                || motion() == animations && hyprland.exists() == active,
                "motion",
            );
        }
        settle();

        suggestions.set_active(!suggestions.is_active());
        clock.set_active(false);
        wait(
            || !overrides.exists(),
            "matching values to drop the overrides",
        );

        window.close();
    }

    #[test]
    fn errors_use_the_names_on_screen() {
        assert_eq!(
            friendly("battery_critical_percent must be lower than battery_low_percent"),
            "Critical battery must be lower than Low battery"
        );
        assert_eq!(
            friendly("notifications.history_days must be greater than zero"),
            "Keep for must be greater than zero"
        );
    }

    fn button(root: &gtk::Widget, tooltip: &str) -> Option<gtk::Button> {
        if let Some(button) = root.downcast_ref::<gtk::Button>()
            && button.tooltip_text().as_deref() == Some(tooltip)
        {
            return Some(button.clone());
        }
        std::iter::successors(root.first_child(), |child| child.next_sibling())
            .find_map(|child| button(&child, tooltip))
    }

    fn open_page(root: &gtk::Widget, title: &str) {
        fn search(widget: &gtk::Widget, title: &str) -> Option<gtk::ListBoxRow> {
            if let Some(row) = widget.downcast_ref::<gtk::ListBoxRow>()
                && row.widget_name() == title
            {
                return Some(row.clone());
            }
            std::iter::successors(widget.first_child(), |child| child.next_sibling())
                .find_map(|child| search(&child, title))
        }
        let row = search(root, title).unwrap();
        let list = row.parent().and_downcast::<gtk::ListBox>().unwrap();
        list.select_row(Some(&row));
        list.emit_by_name::<()>("row-activated", &[&row]);
    }

    fn find_stack(root: &gtk::Widget) -> gtk::Stack {
        fn search(widget: &gtk::Widget) -> Option<gtk::Stack> {
            if let Some(stack) = widget.downcast_ref::<gtk::Stack>()
                && stack.child_by_name("Motion").is_some()
            {
                return Some(stack.clone());
            }
            std::iter::successors(widget.first_child(), |child| child.next_sibling())
                .find_map(|child| search(&child))
        }
        search(root).unwrap()
    }
}
