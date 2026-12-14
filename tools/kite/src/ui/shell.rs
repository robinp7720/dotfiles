use super::{Compose, Event, Filter, Tx, widgets::*};
use crate::{
    goa::Account,
    mail::{Folder, Role},
};
use adw::prelude::*;
use gtk::{Align, glib};

pub struct Shell {
    pub window: adw::ApplicationWindow,
    pub toast: adw::ToastOverlay,
    pub stack: gtk::Stack,
    pub welcome: gtk::Box,
    pub sidebar: adw::OverlaySplitView,
    pub split: adw::NavigationSplitView,
    pub folders: gtk::Box,
    pub account: gtk::Button,
    pub compose: gtk::Button,
    pub compact_compose: gtk::Button,
    pub title: gtk::Label,
    pub refresh: gtk::Button,
    pub progress: gtk::Spinner,
    pub search: gtk::SearchEntry,
    pub unread: gtk::ToggleButton,
    pub starred: gtk::ToggleButton,
    pub all: gtk::ToggleButton,
    pub rows: gtk::ListBox,
    pub notice: gtk::Box,
    pub more: gtk::Button,
    pub messages: gtk::ScrolledWindow,
    pub reader: gtk::ScrolledWindow,
    pub actions: gtk::Box,
    pub position: gtk::Label,
    pub previous: gtk::Button,
    pub next: gtk::Button,
}

impl Shell {
    pub fn new(app: &adw::Application, tx: &Tx) -> Self {
        let window = adw::ApplicationWindow::builder()
            .application(app)
            .title("Kite Mail")
            .default_width(1280)
            .default_height(820)
            .width_request(360)
            .height_request(420)
            .css_classes(["kite"])
            .build();
        style(&window);
        let toast = adw::ToastOverlay::new();
        let stack = gtk::Stack::builder()
            .hhomogeneous(false)
            .vhomogeneous(false)
            .transition_type(gtk::StackTransitionType::Crossfade)
            .transition_duration(150)
            .build();
        toast.set_child(Some(&stack));
        window.set_content(Some(&toast));
        let welcome = v(0);
        let top = h(0);
        top.append(&spacer());
        top.append(&controls());
        welcome.append(&handle(&top));
        let center = v(12);
        center.set_valign(Align::Center);
        center.add_css_class("welcome");
        let clamp = adw::Clamp::builder()
            .maximum_size(430)
            .tightening_threshold(375)
            .child(&center)
            .build();
        welcome.append(&scroll(&clamp));
        stack.add_named(&welcome, Some("welcome"));

        let sidebar = adw::OverlaySplitView::builder()
            .min_sidebar_width(220.0)
            .max_sidebar_width(258.0)
            .sidebar_width_fraction(0.18)
            .build();
        let split = adw::NavigationSplitView::builder()
            .min_sidebar_width(322.0)
            .max_sidebar_width(418.0)
            .sidebar_width_fraction(0.35)
            .build();
        sidebar.set_content(Some(&split));
        stack.add_named(&sidebar, Some("mail"));

        let rail = v(0);
        rail.add_css_class("rail");
        let logo = h(10);
        let kite = gtk::Image::from_paintable(
            art(include_bytes!("../../data/io.github.robinp7720.Kite.svg"))
                .paintable()
                .as_ref(),
        );
        kite.set_pixel_size(34);
        kite.set_size_request(32, 32);
        kite.set_valign(Align::Center);
        logo.append(&kite);
        logo.append(&label("Kite Mail", "brand"));
        logo.set_margin_start(10);
        rail.append(&handle(&logo));
        let compose = button("Compose", "document-edit");
        compose.add_css_class("compose");
        compose.add_css_class("suggested-action");
        compose.set_tooltip_text(Some("New message (Ctrl+N)"));
        click(&compose, tx, || Event::Compose(Compose::New));
        rail.append(&compose);
        let folders = v(3);
        folders.add_css_class("folders");
        folders.set_valign(Align::Start);
        rail.append(&scroll(&folders));
        let account = gtk::Button::builder()
            .css_classes(["flat", "account"])
            .tooltip_text("Switch or manage accounts")
            .build();
        click(&account, tx, || Event::Settings);
        rail.append(&account);
        sidebar.set_sidebar(Some(&rail));

        let list = v(0);
        list.add_css_class("messages");
        let header = h(4);
        let menu = icon_button("sidebar-show", "Show folders");
        menu.set_visible(false);
        menu.connect_clicked(glib::clone!(
            #[weak]
            sidebar,
            move |_| sidebar.set_show_sidebar(true)
        ));
        header.append(&menu);
        let title = line("Inbox", "mailbox-title");
        title.set_margin_start(6);
        header.append(&title);
        let progress = gtk::Spinner::new();
        header.append(&progress);
        let refresh = icon_button("view-refresh", "Refresh (Ctrl+R)");
        click(&refresh, tx, || Event::Refresh);
        header.append(&refresh);
        let compact_compose = icon_button("document-edit", "New message (Ctrl+N)");
        compact_compose.set_visible(false);
        click(&compact_compose, tx, || Event::Compose(Compose::New));
        header.append(&compact_compose);
        let close = controls();
        close.set_visible(false);
        header.append(&close);
        list.append(&handle(&header));
        let search = gtk::SearchEntry::builder()
            .placeholder_text("Search loaded mail")
            .build();
        search.add_css_class("query");
        search.set_tooltip_text(Some("Search loaded messages (Ctrl+F)"));
        search.connect_search_changed(glib::clone!(
            #[strong]
            tx,
            move |_| {
                let _ = tx.try_send(Event::Filter);
            }
        ));
        search.connect_stop_search(|entry| entry.set_text(""));
        list.append(&search);
        let tabs = h(6);
        tabs.add_css_class("filters");
        let all = gtk::ToggleButton::with_label("All");
        all.set_active(true);
        let unread = gtk::ToggleButton::with_label("Unread");
        let starred = gtk::ToggleButton::with_label("Starred");
        unread.set_group(Some(&all));
        starred.set_group(Some(&all));
        for btn in [&all, &unread, &starred] {
            btn.add_css_class("flat");
            btn.connect_toggled(glib::clone!(
                #[strong]
                tx,
                move |b| {
                    if b.is_active() {
                        let _ = tx.try_send(Event::Filter);
                    }
                }
            ));
            tabs.append(btn);
        }
        list.append(&tabs);
        let content = v(0);
        let rows = gtk::ListBox::builder()
            .selection_mode(gtk::SelectionMode::Single)
            .activate_on_single_click(true)
            .show_separators(false)
            .build();
        rows.connect_row_activated(glib::clone!(
            #[strong]
            tx,
            move |_, row| {
                let _ = tx.try_send(Event::Select(row.index() as usize));
            }
        ));
        rows.connect_row_selected(glib::clone!(
            #[strong]
            tx,
            #[weak]
            split,
            move |_, row| {
                if !split.is_collapsed()
                    && let Some(row) = row
                {
                    let _ = tx.try_send(Event::Highlight(row.index() as usize));
                }
            }
        ));
        content.append(&rows);
        let notice = v(6);
        content.append(&notice);
        let more = gtk::Button::builder()
            .label("Load older messages")
            .css_classes(["flat", "more"])
            .build();
        click(&more, tx, || Event::More);
        content.append(&more);
        let messages = scroll(&content);
        list.append(&messages);
        split.set_sidebar(Some(&adw::NavigationPage::new(&list, "Messages")));

        let pane = v(0);
        pane.add_css_class("reading");
        let tools = h(4);
        let back = icon_button("go-previous", "Back to messages");
        back.set_visible(false);
        back.connect_clicked(glib::clone!(
            #[weak]
            split,
            move |_| split.set_show_content(false)
        ));
        tools.append(&back);
        let actions = h(4);
        tools.append(&actions);
        tools.append(&spacer());
        let position = label("", "subtle caption");
        tools.append(&position);
        let previous = icon_button("go-up", "Newer message (Alt+Up)");
        let next = icon_button("go-down", "Older message (Alt+Down)");
        click(&previous, tx, || Event::Step(-1));
        click(&next, tx, || Event::Step(1));
        tools.append(&previous);
        tools.append(&next);
        let reader_controls = controls();
        tools.append(&reader_controls);
        pane.append(&handle(&tools));
        let reader = gtk::ScrolledWindow::builder()
            .vexpand(true)
            .hscrollbar_policy(gtk::PolicyType::Never)
            .build();
        pane.append(&reader);
        split.set_content(Some(&adw::NavigationPage::new(&pane, "Message")));
        split.connect_collapsed_notify(glib::clone!(
            #[weak]
            pane,
            move |split| {
                if split.is_collapsed() {
                    pane.add_css_class("compact");
                } else {
                    pane.remove_css_class("compact");
                }
            }
        ));
        for limit in [1100, 760, 480] {
            let bp = adw::Breakpoint::new(
                adw::BreakpointCondition::parse(&format!("max-width: {limit}sp")).unwrap(),
            );
            for (obj, property) in [
                (sidebar.upcast_ref::<gtk::Widget>(), "collapsed"),
                (menu.upcast_ref(), "visible"),
                (compact_compose.upcast_ref(), "visible"),
            ] {
                bp.add_setter(obj, property, Some(&true.to_value()));
            }
            if limit <= 760 {
                bp.add_setter(&split, "collapsed", Some(&true.to_value()));
                bp.add_setter(&back, "visible", Some(&true.to_value()));
                bp.add_setter(&close, "visible", Some(&true.to_value()));
                bp.add_setter(&position, "visible", Some(&false.to_value()));
            }
            if limit <= 480 {
                for btn in [&previous, &next] {
                    bp.add_setter(btn, "visible", Some(&false.to_value()));
                }
                for controls in [&reader_controls, &close] {
                    bp.add_setter(controls, "decoration-layout", Some(&":close".to_value()));
                }
            }
            window.add_breakpoint(bp);
        }
        Self {
            window,
            toast,
            stack,
            welcome: center,
            sidebar,
            split,
            folders,
            account,
            compose,
            compact_compose,
            title,
            refresh,
            progress,
            search,
            unread,
            starred,
            all,
            rows,
            notice,
            more,
            messages,
            reader,
            actions,
            position,
            previous,
            next,
        }
    }

    pub fn filter(&self) -> Filter {
        if self.unread.is_active() {
            Filter::Unread
        } else if self.starred.is_active() {
            Filter::Starred
        } else {
            Filter::All
        }
    }

    pub fn show_folders(&self, folders: &[Folder], selected: &str, unread: Option<u32>, tx: &Tx) {
        clear(&self.folders);
        let mut custom = false;
        for (i, f) in folders.iter().enumerate() {
            if f.role == Role::Folder && !custom {
                custom = true;
                self.folders
                    .append(&label("Folders", "folder-title subtle"));
            }
            let row = h(12);
            let icon = match f.role {
                Role::Inbox => "mail-unread",
                Role::Sent => "mail-send",
                Role::Archive | Role::All => "package-x-generic",
                Role::Trash => "user-trash",
                Role::Junk => "mail-mark-junk",
                Role::Drafts => "text-x-generic",
                Role::Flagged => "starred",
                Role::Folder => "folder",
            };
            let img = image(icon);
            if custom {
                img.add_css_class(&format!("color-{}", i % 4));
            }
            row.append(&img);
            row.append(&line(&f.label, ""));
            if f.role == Role::Inbox
                && let Some(n) = unread.filter(|&n| n > 0)
            {
                row.append(&label(&n.to_string(), "count"));
            }
            let btn = gtk::Button::builder()
                .css_classes(["flat", "folder"])
                .child(&row)
                .build();
            if f.id == selected {
                btn.add_css_class("current");
                self.title.set_label(&f.label);
            }
            let id = f.id.clone();
            click(&btn, tx, move || Event::Folder(id.clone()));
            self.folders.append(&btn);
        }
    }

    pub fn set_account(&self, source: Option<&Account>) {
        let row = h(10);
        let (name, addr) = source
            .map(|a| {
                (
                    if a.name.is_empty() {
                        a.email.as_str()
                    } else {
                        a.name.as_str()
                    },
                    a.email.as_str(),
                )
            })
            .unwrap_or((crate::sample::NAME, "Sample inbox"));
        row.append(&avatar(name, 34));
        let info = v(1);
        info.append(&line(name, "sender"));
        info.append(&line(addr, "caption subtle"));
        row.append(&info);
        row.append(&image("pan-down"));
        self.account.set_child(Some(&row));
        let error = source.and_then(|a| a.smtp.as_ref().err());
        for btn in [&self.compose, &self.compact_compose] {
            btn.set_sensitive(error.is_none());
            btn.set_tooltip_text(Some(
                error.map(String::as_str).unwrap_or("New message (Ctrl+N)"),
            ));
        }
    }
}
