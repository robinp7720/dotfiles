use super::{Compose, Event, Tx, shell::Shell, widgets::*};
use crate::{
    mail::{Change, Folder, Role},
    message::{Attachment, Body, Summary},
};
use adw::prelude::*;
use chrono::{DateTime, Local};
use gtk::{Align, gdk, gio, glib};

fn date(stamp: i64, long: bool) -> String {
    let Some(t) = DateTime::from_timestamp(stamp, 0).filter(|_| stamp != 0) else {
        return String::new();
    };
    let local = t.with_timezone(&Local);
    let today = Local::now().date_naive();
    let fmt = if long {
        "%e %b %Y, %H:%M"
    } else if local.date_naive() == today {
        "%H:%M"
    } else if Some(local.date_naive()) == today.pred_opt() {
        return "Yesterday".to_owned();
    } else {
        "%e %b"
    };
    local.format(fmt).to_string()
}

pub fn message_row(row: &Summary, outgoing: bool) -> gtk::ListBoxRow {
    let container = h(12);
    container.add_css_class("message");
    if row.unread {
        container.add_css_class("unread");
    }
    let name = if outgoing && !row.to.is_empty() {
        &row.to
    } else {
        &row.name
    };
    let photo = avatar(name, 36);
    photo.set_valign(Align::Start);
    photo.set_margin_top(2);
    container.append(&photo);
    let details = v(3);
    let head = h(6);
    head.append(&line(name, "sender"));
    if row.unread {
        let marker = h(0);
        marker.set_valign(Align::Center);
        marker.add_css_class("unread-dot");
        head.append(&marker);
    }
    head.append(&label(&date(row.date, false), "time subtle"));
    details.append(&head);
    let subject = h(5);
    subject.append(&line(&row.subject, "subject"));
    for (enabled, icon, style) in [
        (row.attached, "mail-attachment", "subtle"),
        (row.starred, "starred", "gold"),
    ] {
        if enabled {
            let img = image(icon);
            img.set_pixel_size(14);
            img.add_css_class(style);
            subject.append(&img);
        }
    }
    details.append(&subject);
    if !row.snippet.is_empty() {
        details.append(&line(&row.snippet, "snippet subtle"));
    }
    container.append(&details);
    gtk::ListBoxRow::builder().child(&container).build()
}

fn attachment(file: &Attachment, shell: &Shell) -> gtk::Button {
    let panel = v(0);
    // Only decode bounded PNG thumbnails. Never hand arbitrary attachment
    // formats to a file handler, render SVG, or request remote images.
    if file.data.len() < 2 * 1024 * 1024
        && file.data.starts_with(b"\x89PNG\r\n\x1a\n")
        && let Some(size) = file.data.get(16..24)
        && u32::from_be_bytes(size[..4].try_into().unwrap()) <= 2400
        && u32::from_be_bytes(size[4..].try_into().unwrap()) <= 1600
        && let Ok(texture) = gdk::Texture::from_bytes(&glib::Bytes::from_owned(file.data.clone()))
    {
        let pic = gtk::Picture::for_paintable(&texture);
        pic.set_content_fit(gtk::ContentFit::Cover);
        pic.set_height_request(156);
        pic.set_can_shrink(true);
        panel.append(&pic);
    }
    let footer = h(10);
    footer.add_css_class("file-info");
    footer.append(&image("mail-attachment"));
    footer.append(&line(&file.name, "file-name"));
    footer.append(&label(&file.size(), "subtle caption"));
    footer.append(&image("folder-download"));
    panel.append(&footer);
    let btn = gtk::Button::builder()
        .child(&panel)
        .css_classes(["flat", "attachment"])
        .tooltip_text("Save attachment")
        .overflow(gtk::Overflow::Hidden)
        .build();
    let file = file.clone();
    let window = shell.window.downgrade();
    let toast = shell.toast.downgrade();
    btn.connect_clicked(move |_| {
        let (Some(window), Some(toast)) = (window.upgrade(), toast.upgrade()) else {
            return;
        };
        let file = file.clone();
        glib::spawn_future_local(async move {
            let dialog = gtk::FileDialog::builder()
                .title("Save attachment")
                .initial_name(&file.name)
                .build();
            match dialog.save_future(Some(&window)).await {
                Ok(dest) => {
                    let result = dest
                        .replace_contents_future(
                            file.data,
                            None,
                            false,
                            gio::FileCreateFlags::PRIVATE
                                | gio::FileCreateFlags::REPLACE_DESTINATION,
                        )
                        .await;
                    let message = if result.is_ok() {
                        "Attachment saved"
                    } else {
                        "Could not save this attachment"
                    };
                    toast.add_toast(adw::Toast::new(message));
                }
                Err(e) if !e.matches(gtk::DialogError::Dismissed) => {
                    toast.add_toast(adw::Toast::new(&e.to_string()))
                }
                Err(_) => {}
            }
        });
    });
    btn
}

impl Shell {
    pub fn tools(&self, row: &Summary, folders: &[Folder], tx: &Tx) {
        clear(&self.actions);
        let add = |icon: &str, title: &str, change: Change| {
            let btn = icon_button(icon, title);
            if icon == "starred" {
                btn.add_css_class("gold");
            }
            let key = row.key.clone();
            click(&btn, tx, move || Event::Change(key.clone(), change.clone()));
            self.actions.append(&btn);
        };
        let (icon, tip) = if row.starred {
            ("starred", "Remove star")
        } else {
            ("non-starred", "Star message")
        };
        add(icon, tip, Change::Star(!row.starred));
        let (icon, tip) = if row.unread {
            ("mail-read", "Mark as read")
        } else {
            ("mail-unread", "Mark as unread")
        };
        add(icon, tip, Change::Read(row.unread));
        for (role, icon, tip) in [
            (Role::Archive, "package-x-generic", "Move to Archive"),
            (Role::Trash, "user-trash", "Move to Trash"),
        ] {
            if let Some(target) = folders.iter().find(|f| f.role == role)
                && target.id != row.key.folder
            {
                add(icon, tip, Change::Move(target.id.clone()));
            }
        }
        if row.key.folder != "INBOX" {
            add("go-home", "Move to Inbox", Change::Move("INBOX".to_owned()));
        }
    }

    pub fn show_body(&self, row: &Summary, body: &Body, tx: &Tx) {
        let pane = v(0);
        pane.add_css_class("letter");
        let subject = wrap(&row.subject, "headline");
        subject.set_selectable(true);
        pane.append(&subject);
        let author = h(12);
        author.add_css_class("author");
        author.append(&avatar(&row.name, 44));
        let info = v(3);
        let name_row = h(6);
        name_row.append(&line(&row.name, "sender"));
        let timestamp = label(&date(row.date, true), "subtle time");
        name_row.append(&timestamp);
        info.append(&name_row);
        let email = wrap(&row.address, "subtle address");
        email.set_selectable(true);
        info.append(&email);
        author.append(&info);
        pane.append(&author);
        let mut details = format!("To  {}", row.to);
        if !body.cc.is_empty() {
            details.push_str(&format!("\nCc  {}", body.cc));
        }
        if !body.reply_to.is_empty() && body.reply_to != row.address {
            details.push_str(&format!("\nReply to  {}", body.reply_to));
        }
        let to = wrap(&details, "subtle address recipients");
        to.set_visible(!row.to.is_empty() || !body.cc.is_empty() || !body.reply_to.is_empty());
        to.set_selectable(true);
        pane.append(&to);
        pane.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
        let content = wrap(&body.text, "body-text");
        content.set_selectable(true);
        pane.append(&content);
        for file in &body.files {
            pane.append(&attachment(file, self));
        }
        let actions = h(10);
        actions.add_css_class("responses");
        for (icon, text, action) in [
            ("mail-reply-sender", "Reply", Compose::Reply),
            ("mail-forward", "Forward", Compose::Forward),
        ] {
            let btn = button(text, icon);
            btn.set_sensitive(self.compose.is_sensitive());
            if text == "Reply" {
                btn.add_css_class("reply");
            }
            click(&btn, tx, move || Event::Compose(action));
            actions.append(&btn);
        }
        pane.append(&actions);
        let clamp = adw::Clamp::builder()
            .maximum_size(792)
            .tightening_threshold(680)
            .child(&pane)
            .build();
        self.reader.set_child(Some(&clamp));
        self.reader.vadjustment().set_value(0.0);
    }
}
