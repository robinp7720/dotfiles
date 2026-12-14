use std::sync::Arc;

use anyhow::{Context, Result, ensure};
use lettre::{
    Message,
    message::{
        Attachment as MimeAttachment, Mailbox, Mailboxes, MultiPart, SinglePart,
        header::ContentType,
    },
};
use mail_parser::{Addr, Address, MessageParser, MimeHeaders};

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Key {
    pub folder: String,
    pub validity: u32,
    pub uid: u32,
}

#[derive(Clone)]
pub struct Summary {
    pub key: Key,
    pub name: String,
    pub address: String,
    pub to: String,
    pub subject: String,
    pub snippet: String,
    pub date: i64,
    pub unread: bool,
    pub starred: bool,
    pub attached: bool,
}

impl Summary {
    pub fn matches(&self, query: &str) -> bool {
        let fields = [
            &self.name,
            &self.address,
            &self.to,
            &self.subject,
            &self.snippet,
        ];
        query.split_whitespace().all(|word| {
            let word = word.to_lowercase();
            fields
                .iter()
                .any(|field| field.to_lowercase().contains(&word))
        })
    }

    pub fn parse(key: Key, prefix: &[u8], fallback_date: i64) -> Self {
        let Some(msg) = MessageParser::default().parse(prefix) else {
            // A malformed message must not bring down its entire folder.
            return Self {
                key,
                name: "Unknown sender".into(),
                address: String::new(),
                to: String::new(),
                subject: "(No subject)".into(),
                snippet: String::new(),
                date: fallback_date,
                unread: false,
                starred: false,
                attached: false,
            };
        };
        let from = msg.from().and_then(Address::first);
        let address = from.and_then(Addr::address).unwrap_or_default();
        let name = from
            .and_then(Addr::name)
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(if address.is_empty() {
                "Unknown sender"
            } else {
                address
            });
        Self {
            key,
            name: clean(name),
            address: clean(address),
            to: addresses(msg.to()),
            subject: clean(
                msg.subject()
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or("(No subject)"),
            ),
            snippet: clean(&msg.body_preview(240).unwrap_or_default()),
            date: msg
                .date()
                .map(|d| d.to_timestamp())
                .unwrap_or(fallback_date),
            unread: false,
            starred: false,
            attached: msg.attachment_count() > 0,
        }
    }
}

fn clean(s: &str) -> String {
    s.replace('\0', "")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn addresses(list: Option<&Address<'_>>) -> String {
    list.into_iter()
        .flat_map(Address::iter)
        .filter_map(Addr::address)
        .map(clean)
        .collect::<Vec<_>>()
        .join(", ")
}

#[derive(Clone)]
pub struct Attachment {
    pub name: String,
    pub data: Arc<[u8]>,
}

impl Attachment {
    pub fn new(name: &str, data: &[u8]) -> Self {
        let base = name.rsplit(['/', '\\']).next().unwrap_or_default();
        let name: String = base.chars().filter(|c| !c.is_control()).take(120).collect();
        Self {
            name: if name.trim_start_matches('.').trim().is_empty() {
                "attachment".to_owned()
            } else {
                name
            },
            data: data.into(),
        }
    }

    pub fn size(&self) -> String {
        match self.data.len() {
            n if n < 1024 => format!("{n} B"),
            n if n < 1024 * 1024 => format!("{:.1} KiB", n as f64 / 1024.0),
            n => format!("{:.1} MiB", n as f64 / (1024.0 * 1024.0)),
        }
    }
}

#[derive(Clone, Default)]
pub struct Body {
    pub text: String,
    pub cc: String,
    pub reply_to: String,
    pub message_id: Option<String>,
    pub files: Vec<Attachment>,
}

impl Body {
    pub fn parse(raw: &[u8]) -> Result<Self> {
        let msg = MessageParser::default()
            .parse(raw)
            .context("Could not decode this message.")?;
        // body_text also converts HTML-only mail. No WebView, external resources
        // or markup interpretation of untrusted email.
        let text = (0..msg.text_body_count())
            .filter_map(|i| msg.body_text(i))
            .collect::<Vec<_>>()
            .join("\n\n")
            .replace("\r\n", "\n")
            .replace('\0', "");
        Ok(Self {
            text: text.trim().to_owned(),
            cc: addresses(msg.cc()),
            reply_to: addresses(msg.reply_to()),
            message_id: msg
                .message_id()
                .filter(|s| !s.contains(['\r', '\n', '<', '>', '\0']))
                .map(str::to_owned),
            files: msg
                .attachments()
                .map(|part| {
                    Attachment::new(
                        part.attachment_name().unwrap_or("attachment"),
                        part.contents(),
                    )
                })
                .collect(),
        })
    }
}

#[derive(Clone, Default)]
pub struct Draft {
    pub to: String,
    pub cc: String,
    pub subject: String,
    pub text: String,
    pub reply_id: Option<String>,
    pub files: Vec<Attachment>,
}

impl Draft {
    pub fn respond(row: &Summary, body: &Body, forward: bool, me: &str) -> Self {
        let prefix = if forward { "Fwd:" } else { "Re:" };
        let subject = if row
            .subject
            .to_lowercase()
            .starts_with(&prefix.to_lowercase())
        {
            row.subject.clone()
        } else {
            format!("{prefix} {}", row.subject)
        };
        let address = if row.address.eq_ignore_ascii_case(me) {
            &row.to
        } else if !body.reply_to.is_empty() {
            &body.reply_to
        } else {
            &row.address
        };
        let quote = body
            .text
            .lines()
            .map(|line| format!("> {line}"))
            .collect::<Vec<_>>()
            .join("\n");
        Self {
            to: if forward {
                String::new()
            } else {
                address.clone()
            },
            subject,
            text: format!("\n\n{} <{}> wrote:\n{quote}", row.name, row.address),
            reply_id: if forward {
                None
            } else {
                body.message_id.clone()
            },
            files: if forward { body.files.clone() } else { vec![] },
            ..Self::default()
        }
    }

    pub fn build(self, name: &str, email: &str) -> Result<Message> {
        ensure!(!self.to.trim().is_empty(), "Enter a recipient.");
        ensure!(
            !self.to.contains(['\r', '\n'])
                && !self.cc.contains(['\r', '\n'])
                && !self.subject.contains(['\r', '\n']),
            "Invalid message header."
        );
        let from = Mailbox::new(
            (!name.is_empty()).then(|| name.to_owned()),
            email.parse().context("Check your account address.")?,
        );
        let mut builder = Message::builder()
            .from(from)
            .subject(self.subject)
            .message_id(None);
        for to in self
            .to
            .parse::<Mailboxes>()
            .context("Check the recipient addresses.")?
        {
            builder = builder.to(to);
        }
        if !self.cc.trim().is_empty() {
            for cc in self
                .cc
                .parse::<Mailboxes>()
                .context("Check the Cc addresses.")?
            {
                builder = builder.cc(cc);
            }
        }
        if let Some(id) = self.reply_id {
            let id = format!("<{id}>");
            builder = builder.in_reply_to(id.clone()).references(id);
        }
        let plain = SinglePart::plain(self.text);
        if self.files.is_empty() {
            Ok(builder.singlepart(plain)?)
        } else {
            let mut mixed = MultiPart::mixed().singlepart(plain);
            for file in self.files {
                mixed = mixed.singlepart(MimeAttachment::new(file.name).body(
                    file.data.to_vec(),
                    ContentType::parse("application/octet-stream")?,
                ));
            }
            Ok(builder.multipart(mixed)?)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn row(data: &[u8]) -> Summary {
        Summary::parse(
            Key {
                folder: "INBOX".into(),
                validity: 9,
                uid: 3,
            },
            data,
            0,
        )
    }

    #[test]
    fn html_is_read_as_text_and_addresses_are_decoded() {
        let raw = b"From: =?utf-8?Q?Ren=C3=A9?= <r@example.org>\r\nSubject: <test>\r\nReply-To: team@example.org\r\nMessage-ID: <xyz@host>\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>Hello &amp; welcome</p><img src=\"https://example.org/tracker\">";
        let row = row(raw);
        let body = Body::parse(raw).unwrap();
        assert_eq!(row.name, "René");
        assert!(row.matches("RENÉ <test>"));
        assert_eq!(body.text, "Hello & welcome");
        let draft = Draft::respond(&row, &body, false, "me@example.org");
        assert_eq!(draft.to, "team@example.org");
        let mail = draft.build("Me", "me@example.org").unwrap().formatted();
        assert!(String::from_utf8_lossy(&mail).contains("In-Reply-To: <xyz@host>"));
    }

    #[test]
    fn compose_round_trip_and_safe_attachment_name() {
        let draft = Draft {
            to: "Alice <a@example.org>, b@example.org".into(),
            cc: "c@example.org".into(),
            subject: "Re: Über das Meer".into(),
            text: "Hello!".into(),
            files: vec![Attachment::new("../../private/notes.txt", b"sample")],
            ..Draft::default()
        };
        let mail = draft.build("Me", "me@example.org").unwrap().formatted();
        let row = row(&mail);
        let body = Body::parse(&mail).unwrap();
        assert_eq!(body.text, "Hello!");
        assert_eq!(body.files[0].name, "notes.txt");
        assert_eq!(&*body.files[0].data, b"sample");
        let reply = Draft::respond(&row, &body, false, "me@example.org");
        assert_eq!(reply.to, "a@example.org, b@example.org");
        assert_eq!(reply.subject, "Re: Über das Meer");
        assert!(reply.files.is_empty());
    }

    #[test]
    fn missing_headers_are_recoverable() {
        let summary = row(b"");
        assert_eq!(summary.subject, "(No subject)");
        assert!(Body::parse(b"").is_err());
    }

    #[test]
    fn malformed_addresses_and_injected_headers_fail() {
        for to in ["", "broken", "a@example.org\nBcc: other@example.org"] {
            let draft = Draft {
                to: to.into(),
                ..Draft::default()
            };
            assert!(draft.build("Me", "me@example.org").is_err());
        }
    }
}
