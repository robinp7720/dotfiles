use super::{Event, Shell, Tx, widgets::*};
use crate::{
    mail::Store,
    message::{Attachment, Draft},
};
use adw::prelude::*;
use anyhow::{Context, Result, ensure};
use gtk::{Align, gio, glib};
use std::{
    cell::{Cell, RefCell},
    io::Read,
    rc::Rc,
};

const MAX_FILES: usize = 20 * 1024 * 1024;

fn field(panel: &gtk::Box, title: &str, initial: &str) -> gtk::Entry {
    let row = h(8);
    row.add_css_class("field");
    let l = label(title, "subtle");
    l.set_width_chars(7);
    row.append(&l);
    let entry = gtk::Entry::builder()
        .text(initial)
        .has_frame(false)
        .hexpand(true)
        .build();
    entry.update_property(&[gtk::accessible::Property::Label(title)]);
    row.append(&entry);
    panel.append(&row);
    entry
}

type Files = Rc<RefCell<Vec<Attachment>>>;

fn show_files(panel: &gtk::Box, files: &Files, dirty: &Rc<Cell<bool>>) {
    clear(panel);
    panel.set_visible(!files.borrow().is_empty());
    for (i, file) in files.borrow().iter().enumerate() {
        let row = h(8);
        row.append(&image("mail-attachment"));
        row.append(&line(&file.name, "file-name"));
        row.append(&label(&file.size(), "subtle caption"));
        let remove = icon_button("window-close", "Remove attachment");
        remove.connect_clicked(glib::clone!(
            #[weak]
            panel,
            #[strong]
            files,
            #[strong]
            dirty,
            move |_| {
                files.borrow_mut().remove(i);
                dirty.set(true);
                show_files(&panel, &files, &dirty);
            }
        ));
        row.append(&remove);
        panel.append(&row);
    }
}

async fn pick_file(file: gio::File, remaining: usize) -> Result<Attachment> {
    let path = file.path().context("Choose a local file.")?;
    gio::spawn_blocking(move || {
        ensure!(path.is_file(), "Choose a regular file.");
        let mut bytes = Vec::new();
        std::fs::File::open(&path)?
            .take((remaining + 1) as u64)
            .read_to_end(&mut bytes)?;
        ensure!(
            bytes.len() <= remaining,
            "Attachments must total 20 MiB or less."
        );
        let name = path
            .file_name()
            .context("Missing file name.")?
            .to_string_lossy();
        Ok(Attachment::new(&name, &bytes))
    })
    .await
    .map_err(|_| anyhow::anyhow!("Could not open this file."))?
}

pub fn present(
    shell: &Shell,
    store: Store,
    draft: Draft,
    name: &str,
    email: &str,
    demo: bool,
    tx: &Tx,
) {
    let title = if demo {
        "New sample message"
    } else {
        "New message"
    };
    let dialog = adw::Dialog::builder()
        .title(title)
        .can_close(false)
        .content_width(680)
        .content_height(580)
        .build();
    let view = adw::ToolbarView::new();
    let header = adw::HeaderBar::new();
    header.set_show_end_title_buttons(false);
    header.set_show_start_title_buttons(false);
    let cancel = gtk::Button::with_label("Cancel");
    cancel.connect_clicked(glib::clone!(
        #[weak]
        dialog,
        move |_| {
            dialog.close();
        }
    ));
    header.pack_start(&cancel);
    let send = button(if demo { "Simulate send" } else { "Send" }, "mail-send");
    send.add_css_class("suggested-action");
    header.pack_end(&send);
    view.add_top_bar(&header);

    let panel = v(0);
    panel.add_css_class("compose-sheet");
    let from = field(&panel, "From", email);
    from.set_editable(false);
    from.set_can_focus(false);
    let to = field(&panel, "To", &draft.to);
    to.set_placeholder_text(Some("Recipients, separated by commas"));
    let cc = field(&panel, "Cc", &draft.cc);
    let subject = field(&panel, "Subject", &draft.subject);
    let text = gtk::TextView::builder()
        .wrap_mode(gtk::WrapMode::WordChar)
        .accepts_tab(false)
        .pixels_below_lines(4)
        .top_margin(16)
        .bottom_margin(16)
        .build();
    let buffer = text.buffer();
    buffer.set_text(&draft.text);
    buffer.place_cursor(&buffer.start_iter());
    panel.append(&scroll(&text));
    let error = wrap("", "error");
    error.set_visible(false);
    panel.append(&error);
    let dirty = Rc::new(Cell::new(false));
    let busy = Rc::new(Cell::new(false));
    let files = Rc::new(RefCell::new(draft.files));
    let file_rows = v(2);
    show_files(&file_rows, &files, &dirty);
    let file_view = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .max_content_height(100)
        .child(&file_rows)
        .build();
    panel.append(&file_view);
    let bottom = h(12);
    bottom.add_css_class("compose-footer");
    let attach = button("Attach", "mail-attachment");
    attach.add_css_class("flat");
    bottom.append(&attach);
    if demo {
        bottom.append(&wrap("Stays in the sample inbox", "subtle caption"));
    }
    bottom.append(&spacer());
    let spinner = gtk::Spinner::builder().valign(Align::Center).build();
    bottom.append(&spinner);
    panel.append(&bottom);
    view.set_content(Some(&panel));
    dialog.set_child(Some(&view));

    for entry in [&to, &cc, &subject] {
        entry.connect_changed(glib::clone!(
            #[strong]
            dirty,
            move |_| dirty.set(true)
        ));
    }
    buffer.connect_changed(glib::clone!(
        #[strong]
        dirty,
        move |_| dirty.set(true)
    ));
    dialog.connect_close_attempt(glib::clone!(
        #[strong]
        dirty,
        #[strong]
        busy,
        move |dialog| {
            if busy.get() {
                return;
            }
            if !dirty.get() {
                dialog.force_close();
                return;
            }
            let confirm = adw::AlertDialog::new(
                Some("Discard this message?"),
                Some("Your changes will be lost."),
            );
            confirm.add_response("keep", "Keep writing");
            confirm.add_response("discard", "Discard");
            confirm.set_close_response("keep");
            confirm.set_default_response(Some("keep"));
            confirm.set_response_appearance("discard", adw::ResponseAppearance::Destructive);
            confirm.connect_response(
                Some("discard"),
                glib::clone!(
                    #[weak]
                    dialog,
                    move |_, _| dialog.force_close()
                ),
            );
            confirm.present(Some(dialog));
        }
    ));

    let window = &shell.window;
    attach.connect_clicked(glib::clone!(
        #[weak]
        window,
        #[weak]
        file_rows,
        #[weak]
        send,
        #[weak]
        error,
        #[strong]
        files,
        #[strong]
        dirty,
        move |attach| {
            attach.set_sensitive(false);
            send.set_sensitive(false);
            let attach = attach.clone();
            let files = files.clone();
            let dirty = dirty.clone();
            glib::spawn_future_local(async move {
                let chooser = gtk::FileDialog::builder().title("Attach a file").build();
                let remaining =
                    MAX_FILES.saturating_sub(files.borrow().iter().map(|f| f.data.len()).sum());
                let result = match chooser.open_future(Some(&window)).await {
                    Ok(file) => pick_file(file, remaining).await.map(Some),
                    Err(e) if e.matches(gtk::DialogError::Dismissed) => Ok(None),
                    Err(e) => Err(e.into()),
                };
                attach.set_sensitive(true);
                send.set_sensitive(true);
                match result {
                    Ok(Some(file)) => {
                        files.borrow_mut().push(file);
                        dirty.set(true);
                        error.set_visible(false);
                        show_files(&file_rows, &files, &dirty);
                    }
                    Ok(None) => {}
                    Err(e) => {
                        error.set_label(&e.to_string());
                        error.set_visible(true);
                    }
                }
            });
        }
    ));

    let name = name.to_owned();
    let email = email.to_owned();
    let tx = tx.clone();
    let toasts = shell.toast.downgrade();
    send.connect_clicked(glib::clone!(
        #[weak]
        dialog,
        #[weak]
        view,
        #[weak]
        error,
        #[weak]
        spinner,
        #[strong]
        to,
        #[strong]
        subject,
        move |_| {
            if busy.replace(true) {
                return;
            }
            let outgoing = Draft {
                to: to.text().to_string(),
                cc: cc.text().to_string(),
                subject: subject.text().to_string(),
                text: buffer
                    .text(&buffer.start_iter(), &buffer.end_iter(), false)
                    .to_string(),
                reply_id: draft.reply_id.clone(),
                files: files.borrow().clone(),
            };
            let (store, name, email, busy, tx, toasts) = (
                store.clone(),
                name.clone(),
                email.clone(),
                busy.clone(),
                tx.clone(),
                toasts.clone(),
            );
            error.set_visible(false);
            view.set_sensitive(false);
            spinner.start();
            glib::spawn_future_local(async move {
                let result = store
                    .run(move |backend| backend.send(outgoing.build(&name, &email)?))
                    .await;
                busy.set(false);
                spinner.stop();
                view.set_sensitive(true);
                match result {
                    Ok(message) => {
                        dialog.force_close();
                        if let Some(toast) = toasts.upgrade() {
                            toast.add_toast(adw::Toast::new(message));
                        }
                        let _ = tx.try_send(Event::Refresh);
                    }
                    Err(e) => {
                        error.set_label(&e.to_string());
                        error.set_visible(true);
                    }
                }
            });
        }
    ));
    if draft.to.is_empty() {
        dialog.set_focus(Some(&to));
    } else {
        dialog.set_focus(Some(&text));
    }
    dialog.present(Some(&shell.window));
}
