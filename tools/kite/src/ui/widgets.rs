use super::{Event, Tx};
use adw::prelude::*;
use gtk::{
    Align,
    Orientation::{Horizontal, Vertical},
    glib, pango,
};

pub fn h(gap: i32) -> gtk::Box {
    gtk::Box::new(Horizontal, gap)
}

pub fn v(gap: i32) -> gtk::Box {
    gtk::Box::new(Vertical, gap)
}

pub fn clear(b: &gtk::Box) {
    while let Some(c) = b.first_child() {
        b.remove(&c);
    }
}

pub fn label(text: &str, class: &str) -> gtk::Label {
    let l = gtk::Label::builder().label(text).xalign(0.0).build();
    for c in class.split_whitespace() {
        l.add_css_class(c);
    }
    l
}

pub fn line(text: &str, class: &str) -> gtk::Label {
    let l = label(text, class);
    l.set_ellipsize(pango::EllipsizeMode::End);
    l.set_hexpand(true);
    l.set_max_width_chars(1);
    l
}

pub fn wrap(text: &str, class: &str) -> gtk::Label {
    let l = label(text, class);
    l.set_wrap(true);
    l.set_wrap_mode(pango::WrapMode::WordChar);
    l
}

pub fn spacer() -> gtk::Box {
    let b = h(0);
    b.set_hexpand(true);
    b
}

pub fn image(icon: &str) -> gtk::Image {
    gtk::Image::from_icon_name(&format!("{icon}-symbolic"))
}

pub fn art(svg: &'static [u8]) -> gtk::Picture {
    let pixbuf =
        gtk::gdk_pixbuf::Pixbuf::from_read(std::io::Cursor::new(svg)).expect("bundled SVG");
    gtk::Picture::for_paintable(&gtk::gdk::Texture::for_pixbuf(&pixbuf))
}

pub fn scroll(widget: &impl IsA<gtk::Widget>) -> gtk::ScrolledWindow {
    gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .child(widget)
        .vexpand(true)
        .build()
}

pub fn handle(header: &gtk::Box) -> gtk::WindowHandle {
    header.add_css_class("topbar");
    gtk::WindowHandle::builder().child(header).build()
}

pub fn controls() -> gtk::WindowControls {
    gtk::WindowControls::new(gtk::PackType::End)
}

pub fn icon_button(icon: &str, title: &str) -> gtk::Button {
    let btn = gtk::Button::from_icon_name(&format!("{icon}-symbolic"));
    btn.set_valign(Align::Center);
    btn.add_css_class("flat");
    btn.set_tooltip_text(Some(title));
    btn.update_property(&[gtk::accessible::Property::Label(title)]);
    btn
}

pub fn button(text: &str, icon: &str) -> gtk::Button {
    let btn = gtk::Button::new();
    let child = adw::ButtonContent::builder()
        .icon_name(format!("{icon}-symbolic"))
        .label(text)
        .build();
    btn.set_child(Some(&child));
    btn.set_valign(Align::Center);
    btn
}

pub fn click(btn: &gtk::Button, tx: &Tx, event: impl Fn() -> Event + 'static) {
    let tx = tx.clone();
    btn.connect_clicked(move |_| {
        let _ = tx.try_send(event());
    });
}

pub fn avatar(name: &str, size: i32) -> gtk::Label {
    let parts: Vec<_> = name.split_whitespace().collect();
    let mut initials = name.chars().take(1).collect::<String>();
    if parts.len() > 1 {
        initials.extend(parts.last().unwrap().chars().take(1));
    }
    let tone = name
        .bytes()
        .fold(0u32, |seed, b| seed.wrapping_mul(31).wrapping_add(b.into()))
        % 7;
    let a = label(&initials.to_uppercase(), &format!("avatar tint-{tone}"));
    a.set_xalign(0.5);
    a.set_size_request(size, size);
    a.set_valign(Align::Center);
    a.set_halign(Align::Center);
    if size > 40 {
        a.add_css_class("large");
    }
    a
}

pub fn status(title: &str, detail: &str, icon: &str) -> gtk::Box {
    let panel = v(10);
    panel.add_css_class("mail-status");
    panel.set_valign(Align::Center);
    panel.set_vexpand(true);
    if icon.is_empty() {
        let spin = gtk::Spinner::new();
        spin.start();
        spin.set_size_request(28, 28);
        panel.append(&spin);
    } else {
        let img = image(icon);
        img.set_pixel_size(36);
        img.add_css_class("subtle");
        panel.append(&img);
    }
    let heading = wrap(title, "section-title");
    heading.set_justify(gtk::Justification::Center);
    heading.set_xalign(0.5);
    panel.append(&heading);
    if !detail.is_empty() {
        let desc = wrap(detail, "subtle");
        desc.set_xalign(0.5);
        desc.set_justify(gtk::Justification::Center);
        panel.append(&desc);
    }
    panel
}

pub fn style(window: &adw::ApplicationWindow) {
    let manager = adw::StyleManager::default();
    let dark = glib::clone!(
        #[weak]
        window,
        move |m: &adw::StyleManager| {
            if m.is_dark() {
                window.add_css_class("dark");
            } else {
                window.remove_css_class("dark");
            }
        }
    );
    dark(&manager);
    manager.connect_dark_notify(dark);
}
