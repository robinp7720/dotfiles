use super::{Event, Tx, shell::Shell, widgets::*};
use crate::goa::Account;
use adw::prelude::*;
use gtk::{Align, glib};

fn provider_panel(tx: &Tx, dialog: Option<&adw::Dialog>) -> gtk::Box {
    let providers = v(8);
    for (kind, title, icon) in [
        ("google", "Google", "goa-panel"),
        ("imap_smtp", "IMAP and SMTP", "mail-unread"),
    ] {
        let row = h(14);
        row.append(&image(icon));
        row.append(&line(title, "sender"));
        row.append(&image("go-next"));
        let b = gtk::Button::builder()
            .child(&row)
            .css_classes(["provider"])
            .build();
        if let Some(d) = dialog {
            b.connect_clicked(glib::clone!(
                #[weak]
                d,
                move |_| {
                    d.close();
                }
            ));
        }
        click(&b, tx, move || Event::Provider(kind.into(), None));
        providers.append(&b);
    }
    providers
}

fn existing(tx: &Tx, account: &Account, dialog: Option<&adw::Dialog>) -> gtk::Box {
    let row = h(8);
    let text = v(2);
    text.append(&line(&account.email, "sender"));
    if let Err(issue) = &account.imap {
        text.append(&wrap(issue, "caption subtle"));
    }
    let button = gtk::Button::builder()
        .child(&text)
        .hexpand(true)
        .css_classes(["flat", "provider"])
        .build();
    let settings = icon_button("preferences-system", "Manage in GNOME Online Accounts");
    for btn in [&button, &settings] {
        let a = account.clone();
        if let Some(d) = dialog {
            btn.connect_clicked(glib::clone!(
                #[weak]
                d,
                move |_| {
                    d.close();
                }
            ));
        }
        if btn == &button && account.imap.is_ok() {
            click(btn, tx, move || Event::Switch(a.path.clone()));
        } else {
            click(btn, tx, move || {
                Event::Provider(a.provider.clone(), Some(a.path.clone()))
            });
        }
    }
    row.append(&button);
    row.append(&settings);
    row
}

impl Shell {
    pub fn welcome(&self, tx: &Tx, accounts: &[Account], error: Option<&str>) {
        self.stack.set_visible_child_name("welcome");
        clear(&self.welcome);
        let sky = art(include_bytes!("../../data/welcome.svg"));
        sky.set_height_request(154);
        self.welcome.append(&sky);
        let heading = label("Kite Mail", "welcome-title");
        heading.set_xalign(0.5);
        self.welcome.append(&heading);
        let description = wrap(
            error.unwrap_or("Sign in with GNOME Online Accounts."),
            "subtle intro",
        );
        description.set_justify(gtk::Justification::Center);
        description.set_xalign(0.5);
        self.welcome.append(&description);
        if error.is_some() {
            let retry = button("Try again", "view-refresh");
            click(&retry, tx, || Event::Connect);
            self.welcome.append(&retry);
        } else {
            for a in accounts {
                self.welcome.append(&existing(tx, a, None));
            }
            self.welcome.append(&provider_panel(tx, None));
        }
        let preview = gtk::Button::builder()
            .label("Explore a sample inbox")
            .css_classes(["flat", "sample"])
            .halign(Align::Center)
            .build();
        click(&preview, tx, || Event::Sample);
        self.welcome.append(&preview);
    }

    pub fn settings(&self, tx: &Tx, accounts: &[Account], demo: bool) {
        let dialog = adw::Dialog::builder()
            .title("Accounts")
            .content_width(418)
            .content_height(420)
            .build();
        let view = adw::ToolbarView::new();
        view.add_top_bar(&adw::HeaderBar::new());
        let content = v(12);
        content.add_css_class("settings");
        if demo {
            content.append(&wrap(
                "You’re exploring a sample inbox. Changes stay here until you leave the preview.",
                "subtle",
            ));
            let exit = button("Leave sample inbox", "go-previous");
            exit.connect_clicked(glib::clone!(
                #[weak]
                dialog,
                move |_| {
                    dialog.close();
                }
            ));
            click(&exit, tx, || Event::ExitSample);
            content.append(&exit);
        } else {
            for a in accounts {
                content.append(&existing(tx, a, Some(&dialog)));
            }
            content.append(&label("Add an account", "section-title"));
            content.append(&provider_panel(tx, Some(&dialog)));
        }
        view.set_content(Some(&scroll(&content)));
        dialog.set_child(Some(&view));
        dialog.present(Some(&self.window));
    }
}
