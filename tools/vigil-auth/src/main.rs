mod polkit;
mod ui;
use gtk4::{self as gtk, gdk, glib, prelude::*};
use polkit::{Request, Session};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

thread_local! {
    static ACTIVE: RefCell<Option<Rc<Prompt>>> = const { RefCell::new(None) };
}

struct Prompt {
    request: Request,
    panel: ui::Panel,
    session: RefCell<Option<Session>>,
    failures: Cell<u8>,
    done: Cell<bool>,
}

fn present(request: Request) {
    // Don't switch a password field out from under someone already typing.
    if ACTIVE.with_borrow(Option::is_some)
        || request.users.is_empty()
        || request.cancel.is_cancelled()
    {
        request.complete(true);
        return;
    }
    let Some(monitor) = ui::monitor() else {
        request.complete(true);
        return;
    };
    let panel = ui::Panel::new(&monitor, &request.message, &request.details, &request.users);
    let p = Rc::new(Prompt {
        request,
        panel,
        session: RefCell::new(None),
        failures: Cell::new(0),
        done: Cell::new(false),
    });
    ACTIVE.set(Some(p.clone()));
    let ui = &p.panel;
    ui.cancel.connect_clicked(glib::clone!(
        #[weak]
        p,
        move |_| p.finish(true)
    ));
    ui.face.connect_clicked(glib::clone!(
        #[weak]
        p,
        move |_| p.choose_method(true)
    ));
    ui.entry.connect_activate(glib::clone!(
        #[weak]
        p,
        move |_| p.submit()
    ));
    ui.submit.connect_clicked(glib::clone!(
        #[weak]
        p,
        move |_| p.submit()
    ));
    ui.account.connect_selected_notify(glib::clone!(
        #[weak]
        p,
        move |_| {
            p.panel.status("", false);
            p.start();
        }
    ));
    let keys = gtk::EventControllerKey::new();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    keys.connect_key_pressed(glib::clone!(
        #[weak]
        p,
        #[upgrade_or]
        glib::Propagation::Proceed,
        move |_, key, _, _| {
            if key == gdk::Key::Escape {
                p.finish(true);
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        }
    ));
    ui.window.add_controller(keys);
    ui.window.connect_close_request(glib::clone!(
        #[weak]
        p,
        #[upgrade_or]
        glib::Propagation::Proceed,
        move |_| {
            p.finish(true);
            glib::Propagation::Stop
        }
    ));
    let invalidated = monitor.connect_invalidate(glib::clone!(
        #[weak]
        p,
        move |_| p.finish(true)
    ));
    ui.window.connect_destroy({
        let monitor = monitor.clone();
        let handler = Cell::new(Some(invalidated));
        move |_| {
            if let Some(handler) = handler.take() {
                monitor.disconnect(handler);
            }
        }
    });
    p.request.cancel.connect_cancelled_local(glib::clone!(
        #[weak]
        p,
        move |_| p.finish(true)
    ));
    if !p.done.get() {
        ui.window.present();
        p.start();
    }
}

impl Prompt {
    fn stop_session(&self) {
        self.panel.entry.set_text("");
        self.panel.entry.set_sensitive(false);
        self.panel.submit.set_sensitive(false);
        let old = self.session.take();
        if let Some(old) = old {
            old.cancel();
        }
    }

    fn finish(&self, cancelled: bool) {
        if self.done.replace(true) {
            return;
        }
        self.stop_session();
        self.panel.window.destroy();
        self.request.complete(cancelled);
        ACTIVE.set(None);
    }

    fn choose_method(&self, face: bool) {
        if self.done.get() || !self.panel.choosing() {
            return;
        }
        let Some(session) = self.session.borrow().clone() else {
            return;
        };
        self.panel.method_selected(face);
        session.choose_method(face);
    }

    fn submit(&self) {
        if self.panel.choosing() {
            return self.choose_method(false);
        }
        if !self.panel.submit.is_sensitive() {
            return;
        }
        let Some(session) = self.session.borrow().clone() else {
            return;
        };
        self.panel.submit.set_sensitive(false);
        self.panel.entry.set_sensitive(false);
        self.panel.status("", false);
        self.panel.submit.set_label("Checking…");
        session.respond(&self.panel.entry);
        self.panel.entry.set_text("");
    }

    fn start(self: &Rc<Self>) {
        if self.done.get() {
            return;
        }
        self.stop_session();
        self.panel.reset_method();
        let index = self.panel.account.selected() as usize;
        if index >= self.request.users.len() {
            return self.finish(true);
        }
        let session = self.request.session(index);
        self.session.replace(Some(session.clone()));
        for signal in ["request", "show-error", "show-info", "completed"] {
            let weak = Rc::downgrade(self);
            session.0.connect_local(signal, false, move |args| {
                let p = weak.upgrade()?;
                let sender = args[0].get::<glib::Object>().ok()?;
                // Cancelling a previous identity can emit completed synchronously.
                if p.session.borrow().as_ref()?.0 != sender {
                    return None;
                }
                match signal {
                    "request" => {
                        p.panel.ask(args[1].get().ok()?, args[2].get().ok()?);
                    }
                    "completed" => {
                        p.session.take();
                        let success = args[1].get::<bool>().ok()?;
                        if success || p.failures.get() >= 2 {
                            p.finish(false);
                        } else {
                            p.failures.set(p.failures.get() + 1);
                            p.panel.status("Authentication failed. Try again.", true);
                            glib::idle_add_local_once(move || {
                                if p.session.borrow().is_none() {
                                    p.start();
                                }
                            });
                        }
                    }
                    _ => p.panel.status(args[1].get().ok()?, signal == "show-error"),
                }
                None
            });
        }
        session.start();
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    gtk::init()?;
    if !gtk4_layer_shell::is_supported() {
        return Err("Wayland layer shell required".into());
    }
    glib::unix_signal_add_local(libc::SIGUSR1, || {
        let prompt = ACTIVE.with_borrow(Clone::clone);
        if let Some(p) = prompt {
            p.finish(true);
        }
        glib::ControlFlow::Continue
    });
    let _registration = polkit::Registration::new()?;
    glib::MainLoop::new(None, false).run();
    Ok(())
}
