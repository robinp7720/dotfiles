mod goa;
mod mail;
mod message;
mod sample;
mod ui;

use adw::prelude::*;
use gtk::{gio, glib};

fn main() -> glib::ExitCode {
    glib::set_application_name("Kite Mail");
    let sample = std::env::args().skip(1).any(|a| a == "--demo");
    let application = adw::Application::builder()
        .application_id("io.github.robinp7720.Kite")
        .flags(if sample {
            gio::ApplicationFlags::NON_UNIQUE
        } else {
            gio::ApplicationFlags::FLAGS_NONE
        })
        .build();
    application.add_main_option(
        "demo",
        glib::Char::from(0),
        glib::OptionFlags::NONE,
        glib::OptionArg::None,
        "Open an isolated sample inbox",
        None,
    );
    application.connect_activate(move |app| {
        if let Some(window) = app.active_window() {
            window.present();
            return;
        }
        // Some icon packs use a warning symbol for mail-unread.
        // Keep mail actions consistent with GNOME's account dialogs.
        if let Some(settings) = gtk::Settings::default() {
            settings.set_gtk_icon_theme_name(Some("Adwaita"));
        }
        let css = gtk::CssProvider::new();
        css.load_from_string(include_str!("ui/style.css"));
        gtk::style_context_add_provider_for_display(
            &gtk::gdk::Display::default().unwrap(),
            &css,
            gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );
        ui::launch(app, sample);
    });
    application.run()
}
