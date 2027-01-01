mod file;
mod hyprland;
mod idle;
mod motion;
mod night;
mod pages;
mod rows;
mod setting;
mod ui;
mod vigil;

use adw::prelude::*;
use gtk::glib;

fn main() -> glib::ExitCode {
    let application = adw::Application::builder()
        .application_id("io.github.robinp7720.ShellSettings")
        .build();
    application.connect_startup(|_| ui::load_style());
    application.connect_activate(|application| match application.active_window() {
        Some(window) => window.present(),
        None => ui::build(application).present(),
    });
    application.run()
}
