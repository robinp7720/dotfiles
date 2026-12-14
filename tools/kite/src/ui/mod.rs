mod accounts;
mod compose;
mod reader;
mod shell;
mod widgets;

use crate::{
    goa::{self, Account},
    mail::{Change, Folder, Page, Remote, Role, Store},
    message::{Body, Draft, Key},
    sample,
};
use adw::prelude::*;
use anyhow::Result;
use gtk::{gdk, glib};
use shell::Shell;
use widgets::*;

type Tx = async_channel::Sender<Event>;
#[derive(Clone, Copy)]
enum Compose {
    New,
    Reply,
    Forward,
}
enum Filter {
    All,
    Unread,
    Starred,
}
enum Event {
    Connect,
    Accounts,
    Provider(String, Option<String>),
    Settings,
    Sample,
    ExitSample,
    Switch(String),
    Folder(String),
    Refresh,
    More,
    Filter,
    Step(isize),
    Select(usize),
    Highlight(usize),
    Compose(Compose),
    Loaded(u64, bool, Result<Page>),
    Opened(u64, Key, Result<Body>),
    Change(Key, Change),
    Changed(u64, Key, Change, Result<()>),
}

struct Inbox {
    ui: Shell,
    tx: Tx,
    client: Option<goa::Client>,
    account: Option<Account>,
    store: Option<Store>,
    folder: String,
    page: Page,
    visible: Vec<usize>,
    selected: Option<Key>,
    opening: Option<glib::JoinHandle<()>>,
    body: Option<Body>,
    generation: u64,
    busy: bool,
}

impl Inbox {
    fn start(&mut self, account: Option<Account>) {
        self.store = Some(match &account {
            Some(a) => Store::new(Remote::new(a.clone())),
            None => Store::new(sample::Sample::new()),
        });
        self.account = account;
        self.ui.set_account(self.account.as_ref());
        self.ui.stack.set_visible_child_name("mail");
        self.page.folders = vec![Folder::new("INBOX", &[])];
        self.page.inbox_unread = None;
        self.switch_folder("INBOX".to_owned());
    }

    fn demo(&self) -> bool {
        self.account.is_none() && self.store.is_some()
    }

    fn sync_accounts(&mut self) {
        if self.demo() {
            return;
        }
        let Some(client) = &self.client else {
            return;
        };
        let accounts = client.accounts();
        let same = self.account.as_ref().and_then(|current| {
            accounts
                .iter()
                .find(|a| a.path == current.path && a.imap.is_ok())
        });
        if let Some(a) = same.or_else(|| accounts.iter().find(|a| a.imap.is_ok())) {
            if Some(a) != self.account.as_ref() {
                self.start(Some(a.clone()));
            }
        } else {
            self.generation += 1;
            self.account = None;
            self.store = None;
            self.clear_messages();
            self.ui.welcome(&self.tx, &accounts, None);
        }
    }

    fn cancel_open(&mut self) {
        if let Some(task) = self.opening.take() {
            task.abort();
        }
    }

    fn clear_messages(&mut self) {
        self.cancel_open();
        self.page.rows.clear();
        self.visible.clear();
        self.page.more = false;
        self.selected = None;
        self.body = None;
        self.ui.rows.remove_all();
        self.ui.more.set_visible(false);
        self.empty_reader();
    }

    fn empty_reader(&self) {
        clear(&self.ui.actions);
        self.ui.position.set_label("");
        self.ui.previous.set_sensitive(false);
        self.ui.next.set_sensitive(false);
        self.ui
            .reader
            .set_child(Some(&status("Select a message", "", "mail-read")));
    }

    fn switch_folder(&mut self, folder: String) {
        self.folder = folder;
        self.ui.split.set_show_content(false);
        if self.ui.sidebar.is_collapsed() {
            self.ui.sidebar.set_show_sidebar(false);
        }
        self.ui.search.set_text("");
        self.ui.all.set_active(true);
        self.ui.messages.vadjustment().set_value(0.0);
        self.clear_messages();
        self.folders();
        self.load(false);
    }

    fn folders(&self) {
        self.ui.show_folders(
            &self.page.folders,
            &self.folder,
            self.page.inbox_unread,
            &self.tx,
        );
    }

    fn set_busy(&mut self, busy: bool) {
        self.busy = busy;
        self.ui.progress.set_visible(busy);
        self.ui.progress.set_spinning(busy);
        self.ui.refresh.set_sensitive(!busy);
        self.ui.more.set_sensitive(!busy);
        self.ui.actions.set_sensitive(!busy);
    }

    fn load(&mut self, append: bool) {
        let Some(store) = self.store.clone() else {
            return;
        };
        self.cancel_open();
        self.generation += 1;
        let generation = self.generation;
        self.set_busy(true);
        if self.page.rows.is_empty() {
            clear(&self.ui.notice);
            self.ui.notice.append(&status("Checking mail…", "", ""));
        }
        let folder = self.folder.clone();
        let before = if append {
            self.page.rows.last().map(|r| r.key.clone())
        } else {
            None
        };
        let tx = self.tx.clone();
        glib::spawn_future_local(async move {
            let result = store.run(move |s| s.page(&folder, before.as_ref())).await;
            let _ = tx.try_send(Event::Loaded(generation, append, result));
        });
    }

    fn loaded(&mut self, append: bool, result: Result<Page>) {
        self.set_busy(false);
        match result {
            Ok(page) => {
                if append {
                    self.page.rows.extend(page.rows);
                    self.page.more = page.more;
                    self.page.inbox_unread = page.inbox_unread;
                } else {
                    self.page = page;
                    self.body = None;
                }
                self.folders();
                self.filter();
            }
            Err(error) => {
                if self.page.rows.is_empty() {
                    clear(&self.ui.notice);
                    self.ui.notice.append(&status(
                        "Couldn’t load mail",
                        &error.to_string(),
                        "network-error",
                    ));
                    let retry = button("Try again", "view-refresh");
                    retry.set_halign(gtk::Align::Center);
                    click(&retry, &self.tx, || Event::Refresh);
                    self.ui.notice.append(&retry);
                } else {
                    self.ui.toast.add_toast(adw::Toast::new(&error.to_string()));
                    if self.body.is_none() {
                        self.filter();
                    }
                }
            }
        }
    }

    fn filter(&mut self) {
        if self.busy && self.page.rows.is_empty() {
            return;
        }
        let filter = self.ui.filter();
        let query = self.ui.search.text();
        let outgoing = self
            .page
            .folders
            .iter()
            .any(|f| f.id == self.folder && matches!(f.role, Role::Sent | Role::Drafts));
        self.visible.clear();
        self.ui.rows.remove_all();
        clear(&self.ui.notice);
        for (i, row) in self.page.rows.iter().enumerate() {
            let show = match filter {
                Filter::Unread => row.unread,
                Filter::Starred => row.starred,
                Filter::All => true,
            };
            if show && row.matches(&query) {
                self.visible.push(i);
                self.ui.rows.append(&reader::message_row(row, outgoing));
            }
        }
        self.ui.more.set_visible(self.page.more);
        if self.visible.is_empty() {
            self.cancel_open();
            let message = if self.page.rows.is_empty() {
                "This folder is empty"
            } else {
                "No matching messages"
            };
            self.ui.notice.append(&status(message, "", "mail-read"));
            self.selected = None;
            self.body = None;
            self.empty_reader();
            self.ui.split.set_show_content(false);
        } else if let Some(i) = self.index() {
            self.select(i, false);
        } else if !self.ui.split.is_collapsed() {
            self.select(0, false);
        } else {
            self.selected = None;
            self.body = None;
            self.empty_reader();
            self.ui.split.set_show_content(false);
        }
    }

    fn index(&self) -> Option<usize> {
        self.visible
            .iter()
            .position(|&i| Some(&self.page.rows[i].key) == self.selected.as_ref())
    }

    fn select(&mut self, i: usize, present: bool) {
        let Some(&j) = self.visible.get(i) else {
            return;
        };
        let row = &self.page.rows[j];
        self.ui.tools(row, &self.page.folders, &self.tx);
        self.ui
            .position
            .set_label(&format!("{} of {}", i + 1, self.visible.len()));
        self.ui.previous.set_sensitive(i > 0);
        self.ui.next.set_sensitive(i + 1 < self.visible.len());
        if let Some(widget) = self.ui.rows.row_at_index(i as i32) {
            self.ui.rows.select_row(Some(&widget));
            glib::idle_add_local_once(glib::clone!(
                #[weak]
                widget,
                move || {
                    if let Some(list) = widget.parent()
                        && let Some(viewport) = list.parent()
                        && let Some(scroller) = viewport
                            .ancestor(gtk::ScrolledWindow::static_type())
                            .and_downcast::<gtk::ScrolledWindow>()
                        && let Some(rect) = widget.compute_bounds(&list)
                    {
                        scroller
                            .vadjustment()
                            .clamp_page(rect.y() as f64, (rect.y() + rect.height()) as f64);
                    }
                }
            ));
        }
        if present {
            self.ui.split.set_show_content(true);
        }
        if Some(&row.key) == self.selected.as_ref()
            && (self.body.is_some() || self.opening.is_some())
        {
            return;
        }
        let key = row.key.clone();
        self.cancel_open();
        self.selected = Some(key.clone());
        self.body = None;
        self.ui
            .reader
            .set_child(Some(&status("Opening message…", "", "")));
        let Some(store) = self.store.clone() else {
            return;
        };
        let tx = self.tx.clone();
        let generation = self.generation;
        let id = key.clone();
        self.opening = Some(glib::spawn_future_local(async move {
            let result = store.run(move |s| s.open(&id)).await;
            let _ = tx.try_send(Event::Opened(generation, key, result));
        }));
    }

    fn change(&mut self, key: Key, change: Change) {
        if self.busy || Some(&key) != self.selected.as_ref() {
            return;
        }
        let Some(store) = self.store.clone() else {
            return;
        };
        let tx = self.tx.clone();
        let generation = self.generation;
        self.set_busy(true);
        let id = key.clone();
        let action = change.clone();
        glib::spawn_future_local(async move {
            let result = store.run(move |s| s.change(&id, &action)).await;
            let _ = tx.try_send(Event::Changed(generation, key, change, result));
        });
    }

    fn changed(&mut self, key: Key, change: Change, result: Result<()>) {
        self.set_busy(false);
        if let Err(e) = result {
            self.ui.toast.add_toast(adw::Toast::new(&e.to_string()));
            return;
        }
        let Some(i) = self.page.rows.iter().position(|r| r.key == key) else {
            return;
        };
        let row = &mut self.page.rows[i];
        let unread = row.unread;
        change.apply(row);
        if key.folder == "INBOX"
            && let Some(n) = &mut self.page.inbox_unread
        {
            *n = n.saturating_sub(unread as u32) + (row.unread && row.key.folder == "INBOX") as u32;
        }
        if let Change::Move(target) = change {
            self.page.rows.remove(i);
            let name = self
                .page
                .folders
                .iter()
                .find(|f| f.id == target)
                .map(|f| &f.label)
                .unwrap_or(&target);
            self.ui
                .toast
                .add_toast(adw::Toast::new(&format!("Moved to {name}")));
        }
        self.folders();
        self.filter();
    }

    fn compose(&self, kind: Compose) {
        if !self.ui.compose.is_sensitive() {
            return;
        }
        let Some(store) = self.store.clone() else {
            return;
        };
        let (name, email) = self
            .account
            .as_ref()
            .map(|a| (a.name.as_str(), a.email.as_str()))
            .unwrap_or((sample::NAME, sample::EMAIL));
        let draft = match kind {
            Compose::New => Draft::default(),
            Compose::Reply | Compose::Forward => {
                let (Some(i), Some(body)) = (self.index(), &self.body) else {
                    return;
                };
                Draft::respond(
                    &self.page.rows[self.visible[i]],
                    body,
                    matches!(kind, Compose::Forward),
                    email,
                )
            }
        };
        compose::present(&self.ui, store, draft, name, email, self.demo(), &self.tx);
    }

    async fn dispatch(&mut self, event: Event) {
        match event {
            Event::Connect => {
                clear(&self.ui.welcome);
                self.ui
                    .welcome
                    .append(&status("Connecting to GNOME Online Accounts…", "", ""));
                self.ui.stack.set_visible_child_name("welcome");
                match goa::Client::new().await {
                    Ok(client) => {
                        let tx = self.tx.clone();
                        client.watch(move || {
                            let _ = tx.try_send(Event::Accounts);
                        });
                        self.client = Some(client);
                        self.sync_accounts();
                    }
                    Err(e) => self.ui.welcome(&self.tx, &[], Some(&e.to_string())),
                }
            }
            Event::Accounts => self.sync_accounts(),
            Event::Provider(kind, path) => {
                if let Some(c) = &self.client {
                    if let Err(e) = c.dialog(&self.ui.window, &kind, path.as_deref()).await {
                        self.ui.toast.add_toast(adw::Toast::new(&e.to_string()));
                    }
                    self.sync_accounts();
                }
            }
            Event::Sample => self.start(None),
            Event::ExitSample => {
                self.store = None;
                self.clear_messages();
                if self.client.is_some() {
                    self.sync_accounts();
                } else {
                    let _ = self.tx.try_send(Event::Connect);
                }
            }
            Event::Settings => {
                let accounts = self
                    .client
                    .as_ref()
                    .map(|c| c.accounts())
                    .unwrap_or_default();
                self.ui.settings(&self.tx, &accounts, self.demo());
            }
            Event::Switch(path) => {
                if let Some(c) = &self.client
                    && let Some(a) = c.accounts().into_iter().find(|a| a.path == path)
                {
                    self.start(Some(a));
                }
            }
            Event::Folder(folder) => self.switch_folder(folder),
            Event::Refresh if !self.busy => self.load(false),
            Event::More if !self.busy && self.page.more => self.load(true),
            Event::Loaded(id, append, result) if id == self.generation => {
                self.loaded(append, result)
            }
            Event::Filter if self.store.is_some() => self.filter(),
            Event::Step(step) => {
                if let Some(i) = self.index().unwrap_or(0).checked_add_signed(step) {
                    self.select(i, true);
                }
            }
            Event::Select(i) => self.select(i, true),
            Event::Highlight(i)
                if self.index() != Some(i)
                    && self
                        .ui
                        .rows
                        .selected_row()
                        .is_some_and(|r| r.index() as usize == i) =>
            {
                self.select(i, false)
            }
            Event::Opened(id, key, result)
                if id == self.generation && Some(&key) == self.selected.as_ref() =>
            {
                self.opening = None;
                match result {
                    Ok(body) => {
                        if let Some(i) = self.index() {
                            self.ui
                                .show_body(&self.page.rows[self.visible[i]], &body, &self.tx);
                            self.body = Some(body);
                        }
                    }
                    Err(e) => self.ui.reader.set_child(Some(&status(
                        "Couldn’t open message",
                        &e.to_string(),
                        "dialog-warning",
                    ))),
                }
            }
            Event::Change(key, change) => self.change(key, change),
            Event::Changed(id, key, change, result) if id == self.generation => {
                self.changed(key, change, result)
            }
            Event::Compose(kind) => self.compose(kind),
            _ => {}
        }
    }
}

fn shortcuts(ui: &Shell, tx: &Tx) {
    let keys = gtk::EventControllerKey::new();
    let tx = tx.clone();
    let search = ui.search.downgrade();
    let win = ui.window.downgrade();
    let split = ui.split.downgrade();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    keys.connect_key_pressed(move |_, key, _, state| {
        use glib::Propagation::*;
        let (Some(window), Some(split), Some(search)) =
            (win.upgrade(), split.upgrade(), search.upgrade())
        else {
            return Proceed;
        };
        if window.visible_dialog().is_some() || !split.is_mapped() {
            return Proceed;
        }
        let ctrl = state.contains(gdk::ModifierType::CONTROL_MASK);
        let alt = state.contains(gdk::ModifierType::ALT_MASK);
        let event = match key {
            gdk::Key::n if ctrl => Event::Compose(Compose::New),
            gdk::Key::r if ctrl => Event::Refresh,
            gdk::Key::f if ctrl => {
                split.set_show_content(false);
                search.grab_focus();
                return Stop;
            }
            gdk::Key::Up if alt => Event::Step(-1),
            gdk::Key::Down if alt => Event::Step(1),
            _ => return Proceed,
        };
        let _ = tx.try_send(event);
        Stop
    });
    ui.window.add_controller(keys);
}

pub fn launch(app: &adw::Application, demo: bool) {
    let (tx, rx) = async_channel::unbounded();
    let ui = Shell::new(app, &tx);
    shortcuts(&ui, &tx);
    ui.window.connect_close_request(glib::clone!(
        #[strong]
        tx,
        move |win| {
            if let Some(dialog) = win.visible_dialog() {
                dialog.close();
                return glib::Propagation::Stop;
            }
            tx.close();
            glib::Propagation::Proceed
        }
    ));
    ui.window.present();
    let _ = tx.try_send(if demo { Event::Sample } else { Event::Connect });
    glib::spawn_future_local(async move {
        let mut inbox = Inbox {
            ui,
            tx,
            client: None,
            account: None,
            store: None,
            folder: String::new(),
            page: Page {
                folders: vec![],
                rows: vec![],
                inbox_unread: None,
                more: false,
            },
            visible: vec![],
            selected: None,
            opening: None,
            body: None,
            generation: 0,
            busy: false,
        };
        while let Ok(event) = rx.recv().await {
            inbox.dispatch(event).await;
        }
    });
}
