//! An in-memory mailbox. It has no connection to GOA or to either mail transport.
use crate::{
    mail::{Backend, Change, Folder, Page},
    message::{Attachment, Body, Key, Summary},
};
use anyhow::{Context, Result};
use chrono::Local;
use gtk::gdk_pixbuf::Pixbuf;

pub const NAME: &str = "Alex Morgan";
pub const EMAIL: &str = "alex@example.org";

pub struct Sample(Vec<(Summary, Body)>);

impl Sample {
    pub fn new() -> Self {
        let now = Local::now().timestamp();
        let mut items = vec![];
        let mut add =
            |folder: &str, name: &str, minutes, unread, starred, subject: &str, text: &str| {
                let uid = (items.len() + 1) as u32;
                let key = Key {
                    folder: folder.into(),
                    validity: 1,
                    uid,
                };
                let address = if name == NAME {
                    EMAIL.to_owned()
                } else {
                    format!("{}@example.org", name.to_lowercase().replace(' ', "."))
                };
                let to = if name == NAME {
                    "jonas.weber@example.org"
                } else {
                    EMAIL
                };
                let raw = format!(
                    "From: {name} <{address}>\r\nTo: {to}\r\nSubject: {subject}\r\n\r\n{text}"
                );
                let mut row = Summary::parse(key, raw.as_bytes(), now - minutes * 60i64);
                row.unread = unread;
                row.starred = starred;
                items.push((
                    row,
                    Body {
                        text: text.to_owned(),
                        ..Body::default()
                    },
                ));
            };
        add(
            "INBOX",
            "Mira Chen",
            8,
            false,
            false,
            "A weekend by the sea",
            "Hi Alex,\n\nI finished the illustration for the cover of our coastal guide. I kept the lighthouse and gave the sky a little more room for the title.\n\nCan we meet at the print studio on Friday? I’d love to see how those blues look on the warmer paper.\n\nSee you soon,\nMira",
        );
        add(
            "INBOX",
            "Jonas Weber",
            34,
            true,
            true,
            "First proofs are ready",
            "The printer dropped off two versions this morning. The uncoated stock is my favourite. Can you come by around three?",
        );
        add(
            "INBOX",
            "Studio Atlas",
            72,
            true,
            false,
            "Your space is booked",
            "We’ve reserved the sunlit studio on the first floor for Friday, 14:00–17:00.\n\nYou’ll find the key at reception.",
        );
        add(
            "INBOX",
            "Nina Patel",
            113,
            false,
            false,
            "Re: Saturday’s ride",
            "Let’s meet by the old bridge at nine. I’ll bring an extra light and a thermos of coffee.\n\nNina",
        );
        add(
            "INBOX",
            "Theo Martin",
            195,
            true,
            false,
            "Notes from the workshop",
            "Thanks for bringing the samples. I’ve put the notes from each table in the shared folder, along with a few sketches from the afternoon.",
        );
        add(
            "INBOX",
            "Lena Ortiz",
            350,
            false,
            true,
            "Three places to stop in Porto",
            "I finally found that little bookshop we talked about! It’s on the way down to the river. Leave some room in your bag.",
        );
        add(
            "INBOX",
            "Field Journal",
            1490,
            false,
            false,
            "The quiet side of the harbour",
            "A walk through the city before sunrise, with the bakers, the ferry crews and one very patient heron.",
        );
        add(
            "INBOX",
            "Owen Brooks",
            1760,
            true,
            false,
            "Dinner next week?",
            "We’re cooking at home on Tuesday. Would you like to come by at seven?\n\nOwen",
        );
        add(
            "INBOX",
            "Ari Park",
            2880,
            false,
            false,
            "Film scans",
            "Your negatives are ready to collect at the lab. We’re here until six every weekday.",
        );
        add(
            "Sent",
            NAME,
            950,
            false,
            false,
            "Re: Paper samples",
            "Thanks for sending these over. Let’s start with the warmer one.",
        );
        add(
            "Drafts",
            NAME,
            1420,
            false,
            false,
            "Exhibition opening",
            "I’d love to invite you to our opening on Saturday.",
        );
        add(
            "Archive",
            "Paper Club",
            3720,
            false,
            false,
            "Spring catalogue",
            "The new paper colours are here.",
        );
        add(
            "Studio",
            "Jonas Weber",
            4010,
            false,
            false,
            "Studio key",
            "I’ve left the spare with the front desk.",
        );
        add(
            "Travel",
            "Lena Ortiz",
            5520,
            false,
            false,
            "Train times",
            "The early train takes just under three hours.",
        );
        add(
            "Receipts",
            "Film Lab",
            6230,
            false,
            false,
            "Your receipt",
            "Thank you for supporting our independent lab.",
        );
        if let Ok(pixbuf) =
            Pixbuf::from_read(std::io::Cursor::new(include_bytes!("../data/coast.svg")))
            && let Ok(png) = pixbuf.save_to_bufferv("png", &[])
        {
            items[0].0.attached = true;
            items[0]
                .1
                .files
                .push(Attachment::new("Coastal guide.png", &png));
        }
        Self(items)
    }
}

impl Backend for Sample {
    fn page(&mut self, folder: &str, _: Option<&Key>) -> Result<Page> {
        let folders = [
            "INBOX", "Sent", "Drafts", "Archive", "Spam", "Trash", "Studio", "Travel", "Receipts",
        ]
        .map(|name| Folder::new(name, &[]))
        .into();
        let rows = self
            .0
            .iter()
            .filter(|(row, _)| row.key.folder == folder)
            .map(|(row, _)| row.clone())
            .collect();
        let unread = self
            .0
            .iter()
            .filter(|(r, _)| r.key.folder == "INBOX" && r.unread)
            .count();
        Ok(Page {
            folders,
            rows,
            more: false,
            inbox_unread: Some(unread as u32),
        })
    }

    fn open(&mut self, key: &Key) -> Result<Body> {
        self.0
            .iter()
            .find(|(r, _)| &r.key == key)
            .map(|(_, b)| b.clone())
            .context("Message has moved.")
    }

    fn change(&mut self, key: &Key, change: &Change) -> Result<()> {
        let (row, _) = self
            .0
            .iter_mut()
            .find(|(r, _)| &r.key == key)
            .context("Message has moved.")?;
        change.apply(row);
        Ok(())
    }

    fn send(&mut self, message: lettre::Message) -> Result<&'static str> {
        let key = Key {
            folder: "Sent".into(),
            validity: 1,
            uid: (self.0.len() + 1) as u32,
        };
        let raw = message.formatted();
        self.0.insert(
            0,
            (
                Summary::parse(key, &raw, Local::now().timestamp()),
                Body::parse(&raw)?,
            ),
        );
        Ok("Saved to sample Sent. No email was sent.")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::message::Draft;

    #[test]
    fn reading_keeps_unread_and_changes_stay_in_this_mailbox() -> Result<()> {
        let mut sample = Sample::new();
        let inbox = sample.page("INBOX", None)?;
        let key = &inbox.rows.iter().find(|r| r.unread).unwrap().key;
        let unread = inbox.inbox_unread.unwrap();
        sample.open(key)?;
        assert_eq!(sample.page("INBOX", None)?.inbox_unread, Some(unread));
        sample.change(key, &Change::Read(true))?;
        sample.change(key, &Change::Star(true))?;
        sample.change(key, &Change::Move("Trash".into()))?;
        assert_eq!(sample.page("INBOX", None)?.inbox_unread, Some(unread - 1));
        assert!(sample.open(key).is_err());
        let trash = sample.page("Trash", None)?;
        assert_eq!(trash.rows.len(), 1);
        assert!(trash.rows[0].starred);
        assert!(!trash.rows[0].unread);
        assert!(Sample::new().page("Trash", None)?.rows.is_empty());
        Ok(())
    }

    #[test]
    fn forwarding_preserves_the_sample_image_in_sent() -> Result<()> {
        let mut sample = Sample::new();
        let row = &sample.page("INBOX", None)?.rows[0];
        let body = sample.open(&row.key)?;
        assert_eq!(body.files.len(), 1);
        let mut draft = Draft::respond(row, &body, true, EMAIL);
        assert!(draft.to.is_empty());
        draft.to = "test@example.org".into();
        sample.send(draft.build(NAME, EMAIL)?)?;
        let sent = sample.page("Sent", None)?;
        assert!(sent.rows[0].matches("fwd: test@example.org"));
        let saved = sample.open(&sent.rows[0].key)?;
        assert_eq!(saved.files[0].data, body.files[0].data);
        Ok(())
    }
}
