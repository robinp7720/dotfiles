use crate::{
    goa::{Account, Auth, Server},
    message::{Body, Key, Summary},
};
use anyhow::{Context, Result, anyhow, ensure};
use base64::{Engine, engine::general_purpose::STANDARD_NO_PAD};
use imap::{Session, types::Flag};
use imap_proto::{NameAttribute, Response, Status};
use lettre::{
    Message, SmtpTransport, Transport,
    transport::smtp::authentication::{Credentials, Mechanism},
};
use native_tls::{TlsConnector, TlsStream};
use std::{
    io::{BufRead, BufReader, Read, Write},
    net::{TcpStream, ToSocketAddrs},
    sync::mpsc,
    time::Duration,
};

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Role {
    Inbox,
    Flagged,
    Sent,
    Drafts,
    Archive,
    All,
    Junk,
    Trash,
    Folder,
}

#[derive(Clone)]
pub struct Folder {
    pub id: String,
    pub label: String,
    pub role: Role,
}

impl Folder {
    pub fn new(id: &str, attrs: &[NameAttribute<'_>]) -> Self {
        use NameAttribute as A;
        let mut label = decode_name(id);
        let role = attrs
            .iter()
            .find_map(|attr| match attr {
                A::Sent => Some(Role::Sent),
                A::Drafts => Some(Role::Drafts),
                A::Trash => Some(Role::Trash),
                A::Archive => Some(Role::Archive),
                A::Junk => Some(Role::Junk),
                A::All => Some(Role::All),
                A::Flagged => Some(Role::Flagged),
                _ => None,
            })
            .unwrap_or_else(|| match id.to_ascii_lowercase().as_str() {
                "inbox" => Role::Inbox,
                "sent" | "sent messages" | "sent items" => Role::Sent,
                "drafts" => Role::Drafts,
                "archive" | "archives" => Role::Archive,
                "spam" | "junk" => Role::Junk,
                "trash" | "deleted items" => Role::Trash,
                _ => Role::Folder,
            });
        if role == Role::Inbox {
            label = "Inbox".to_owned();
        } else if role != Role::Folder
            && let Some(short) = label.strip_prefix("[Gmail]/")
        {
            label = short.to_owned();
        }
        Self {
            id: if role == Role::Inbox { "INBOX" } else { id }.into(),
            label,
            role,
        }
    }
}

// IMAP4rev1 uses modified UTF-7. The original, undecoded ID is retained for commands.
fn decode_name(mut raw: &str) -> String {
    let mut name = String::new();
    while let Some((head, tail)) = raw.split_once('&') {
        let Some((encoded, rest)) = tail.split_once('-') else {
            break;
        };
        name.push_str(head);
        if encoded.is_empty() {
            name.push('&');
        } else if let Ok(bytes) = STANDARD_NO_PAD.decode(encoded.replace(',', "/"))
            && bytes.len() % 2 == 0
        {
            let utf16: Vec<_> = bytes
                .chunks_exact(2)
                .map(|p| u16::from_be_bytes([p[0], p[1]]))
                .collect();
            name.push_str(&String::from_utf16_lossy(&utf16).replace('\0', ""));
        } else {
            name.push_str(&format!("&{encoded}-"));
        }
        raw = rest;
    }
    name.push_str(raw);
    name
}

pub struct Page {
    pub folders: Vec<Folder>,
    pub rows: Vec<Summary>,
    pub more: bool,
    pub inbox_unread: Option<u32>,
}

#[derive(Clone)]
pub enum Change {
    Read(bool),
    Star(bool),
    Move(String),
}

impl Change {
    pub fn apply(&self, row: &mut Summary) {
        match self {
            Self::Read(read) => row.unread = !read,
            Self::Star(star) => row.starred = *star,
            Self::Move(folder) => row.key.folder.clone_from(folder),
        }
    }
}

pub trait Backend: Send {
    fn page(&mut self, folder: &str, before: Option<&Key>) -> Result<Page>;
    fn open(&mut self, key: &Key) -> Result<Body>;
    fn change(&mut self, key: &Key, change: &Change) -> Result<()>;
    fn send(&mut self, message: Message) -> Result<&'static str>;
}

type Job = Box<dyn FnOnce(&mut dyn Backend) + Send>;

// Serialize work per account so that SELECT and the following UID command
// cannot interleave. Dropping the last handle retires the worker.
#[derive(Clone)]
pub struct Store(mpsc::Sender<Job>);

impl Store {
    pub fn new(mut backend: impl Backend + 'static) -> Self {
        let (tx, rx) = mpsc::channel::<Job>();
        std::thread::spawn(move || {
            for job in rx {
                job(&mut backend);
            }
        });
        Self(tx)
    }

    pub async fn run<T: Send + 'static>(
        &self,
        work: impl FnOnce(&mut dyn Backend) -> Result<T> + Send + 'static,
    ) -> Result<T> {
        let (tx, rx) = async_channel::bounded(1);
        self.0
            .send(Box::new(move |backend| {
                if !tx.is_closed() {
                    let _ = tx.try_send(work(backend));
                }
            }))
            .map_err(|_| anyhow!("Reconnect to this account."))?;
        rx.recv().await.context("Reconnect to this account.")?
    }
}

pub struct Remote {
    account: Account,
    connection: Option<Imap>,
    folders: Vec<Folder>,
}

struct Xoauth<'a>(&'a str, &'a str);
impl imap::Authenticator for Xoauth<'_> {
    type Response = String;
    fn process(&self, challenge: &[u8]) -> String {
        if challenge.is_empty() {
            format!("user={}\x01auth=Bearer {}\x01\x01", self.0, self.1)
        } else {
            String::new()
        }
    }
}

// ClientBuilder does not expose socket deadlines. Bound the connection and
// every read/write so a stalled mail server cannot strand the account worker.
fn tls_client(server: &Server) -> Result<imap::Client<TlsStream<TcpStream>>> {
    let mut socket = (server.host.as_str(), server.port)
        .to_socket_addrs()?
        .find_map(|address| TcpStream::connect_timeout(&address, Duration::from_secs(10)).ok())
        .context("IMAP server unavailable.")?;
    socket.set_read_timeout(Some(Duration::from_secs(30)))?;
    socket.set_write_timeout(Some(Duration::from_secs(30)))?;
    if !server.implicit_tls {
        // Only the greeting and STARTTLS command cross the cleartext channel.
        let mut reader = BufReader::new(&mut socket);
        let mut line = Vec::new();
        (&mut reader).take(8192).read_until(b'\n', &mut line)?;
        ensure!(
            matches!(
                Response::from_bytes(&line),
                Ok((
                    _,
                    Response::Data {
                        status: Status::Ok,
                        ..
                    }
                ))
            ),
            "Invalid IMAP greeting."
        );
        reader.get_mut().write_all(b"K1 STARTTLS\r\n")?;
        line.clear();
        (&mut reader).take(8192).read_until(b'\n', &mut line)?;
        ensure!(
            matches!(Response::from_bytes(&line), Ok((_,Response::Done{tag,status:Status::Ok,..})) if tag.0=="K1"),
            "The IMAP server refused STARTTLS."
        );
    }
    let stream = TlsConnector::new()?.connect(&server.host, socket)?;
    let mut client = imap::Client::new(stream);
    if server.implicit_tls {
        client.read_greeting()?;
    }
    Ok(client)
}

fn connect(server: &Server) -> Result<Imap> {
    let client = tls_client(server).context("Could not establish an encrypted IMAP connection.")?;
    let secret = server.auth.secret("imap-password")?;
    if matches!(server.auth, Auth::OAuth2(_)) {
        client.authenticate("XOAUTH2", &Xoauth(&server.user, &secret))
    } else {
        client.login(&server.user, &*secret)
    }
    .map_err(|_| anyhow!("IMAP sign-in failed. Check this account in GNOME Online Accounts."))
}

fn submit(server: &Server, message: &Message) -> Result<()> {
    let mut builder = if server.implicit_tls {
        SmtpTransport::relay(&server.host)?
    } else {
        SmtpTransport::starttls_relay(&server.host)?
    }
    .port(server.port)
    .timeout(Some(Duration::from_secs(30)));
    if !matches!(server.auth, Auth::None) {
        let secret = server.auth.secret("smtp-password")?;
        builder = builder.credentials(Credentials::new(server.user.clone(), secret.to_string()));
        if matches!(server.auth, Auth::OAuth2(_)) {
            builder = builder.authentication(vec![Mechanism::Xoauth2]);
        }
    }
    builder
        .build()
        .send(message)
        .context("SMTP submission failed. Check your connection and account settings.")?;
    Ok(())
}

type Imap = Session<TlsStream<TcpStream>>;

impl Remote {
    pub fn new(account: Account) -> Self {
        Self {
            account,
            connection: None,
            folders: vec![],
        }
    }

    fn session(&mut self) -> Result<&mut Imap> {
        if let Some(session) = &mut self.connection
            && session.noop().is_err()
        {
            self.connection = None;
        }
        if self.connection.is_none() {
            self.connection = Some(connect(
                self.account.imap.as_ref().map_err(|s| anyhow!("{s}"))?,
            )?);
        }
        Ok(self.connection.as_mut().unwrap())
    }

    fn select(&mut self, key: &Key, write: bool) -> Result<&mut Imap> {
        let session = self.session()?;
        let info = if write {
            session.select(&key.folder)?
        } else {
            session.examine(&key.folder)?
        };
        ensure!(
            info.uid_validity == Some(key.validity),
            "This folder has changed. Refresh it first."
        );
        ensure!(!write || !info.is_read_only, "This folder is read-only.");
        Ok(session)
    }
}

const PAGE_SIZE: usize = 50;
const MAX_MESSAGE: u32 = 32 * 1024 * 1024;

impl Backend for Remote {
    fn page(&mut self, folder: &str, before: Option<&Key>) -> Result<Page> {
        if before.is_none() {
            let list = self.session()?.list(Some(""), Some("*"))?;
            self.folders = list
                .iter()
                .filter(|n| !n.attributes().contains(&NameAttribute::NoSelect))
                .map(|n| Folder::new(n.name(), n.attributes()))
                .collect();
            if !self.folders.iter().any(|f| f.role == Role::Inbox) {
                self.folders.push(Folder::new("INBOX", &[]));
            }
            self.folders
                .sort_by_key(|f| (f.role, f.label.to_lowercase()));
        }
        let session = self.session()?;
        let inbox_unread = session
            .status("INBOX", "(UNSEEN)")
            .ok()
            .and_then(|i| i.unseen);
        let info = session.examine(folder)?;
        let validity = info
            .uid_validity
            .context("The server did not supply a folder ID.")?;
        let search = if let Some(key) = before {
            ensure!(
                key.validity == validity && key.folder == folder && key.uid > 1,
                "Refresh this folder first."
            );
            format!("UNDELETED UID 1:{}", key.uid - 1)
        } else {
            "UNDELETED".into()
        };
        let mut ids: Vec<_> = session.uid_search(search)?.into_iter().collect();
        ids.sort_unstable_by(|a, b| b.cmp(a));
        let more = ids.len() > PAGE_SIZE;
        ids.truncate(PAGE_SIZE);
        let mut rows = vec![];
        if !ids.is_empty() {
            let set = ids.iter().map(u32::to_string).collect::<Vec<_>>().join(",");
            // Fetch envelope fields separately so large routing headers do not
            // crowd out the sender and subject. Never mark previews as seen.
            let fetched = session.uid_fetch(set,
                "(UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM TO DATE SUBJECT CONTENT-TYPE CONTENT-TRANSFER-ENCODING)] BODY.PEEK[TEXT]<0.4096>)")?;
            for item in fetched.iter() {
                let (Some(uid), Some(headers)) = (item.uid, item.header()) else {
                    continue;
                };
                if !ids.contains(&uid) {
                    continue;
                }
                let key = Key {
                    folder: folder.into(),
                    validity,
                    uid,
                };
                let prefix = [headers, item.text().unwrap_or_default()].concat();
                let mut row = Summary::parse(
                    key,
                    &prefix,
                    item.internal_date()
                        .map(|d| d.timestamp())
                        .unwrap_or_default(),
                );
                row.unread = !item.flags().contains(&Flag::Seen);
                row.starred = item.flags().contains(&Flag::Flagged);
                rows.push(row);
            }
            ensure!(
                !rows.is_empty(),
                "Could not read the message list. Refresh this folder."
            );
            rows.sort_by_key(|row| std::cmp::Reverse(row.key.uid));
        }
        Ok(Page {
            folders: self.folders.clone(),
            rows,
            more,
            inbox_unread,
        })
    }

    fn open(&mut self, key: &Key) -> Result<Body> {
        let fetch = self.select(key, false)?.uid_fetch(
            key.uid.to_string(),
            format!("(UID RFC822.SIZE BODY.PEEK[]<0.{}>)", MAX_MESSAGE + 1),
        )?;
        let msg = fetch
            .iter()
            .find(|f| f.uid == Some(key.uid) && f.body().is_some())
            .context("This message has moved. Refresh the folder.")?;
        let raw = msg.body().unwrap();
        ensure!(
            msg.size.unwrap_or_default() <= MAX_MESSAGE && raw.len() <= MAX_MESSAGE as usize,
            "This message exceeds the 32 MiB reading limit."
        );
        Body::parse(raw)
    }

    fn change(&mut self, key: &Key, change: &Change) -> Result<()> {
        let session = self.select(key, true)?;
        let uid = key.uid.to_string();
        let (enable, flag) = match change {
            Change::Star(v) => (*v, "\\Flagged"),
            Change::Read(v) => (*v, "\\Seen"),
            Change::Move(folder) => {
                // Never fall back to EXPUNGE, which can remove unrelated mail.
                ensure!(
                    session.capabilities()?.has_str("MOVE"),
                    "This server does not support moving messages."
                );
                session.uid_mv(uid, folder)?;
                return Ok(());
            }
        };
        let op = if enable { "+" } else { "-" };
        let updated = session.uid_store(uid, format!("{op}FLAGS ({flag})"))?;
        ensure!(
            updated
                .iter()
                .any(|f| f.uid == Some(key.uid) && f.flags().contains(&Flag::from(flag)) == enable),
            "The server did not confirm the change. Refresh this folder."
        );
        Ok(())
    }

    fn send(&mut self, message: Message) -> Result<&'static str> {
        let server = self.account.smtp.as_ref().map_err(|s| anyhow!("{s}"))?;
        submit(server, &message)?;
        // SMTP accepted this message. A failed filing step must never prompt a resend.
        if self.account.provider != "google"
            && let Some(sent) = self
                .folders
                .iter()
                .find(|f| f.role == Role::Sent)
                .map(|f| f.id.clone())
            && self
                .session()
                .and_then(|s| {
                    Ok(s.append(&sent, &message.formatted())
                        .flag(Flag::Seen)
                        .finish()?)
                })
                .is_err()
        {
            return Ok("Message sent. Could not save a copy in Sent.");
        }
        Ok("Message sent")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn folders_keep_wire_ids_and_honor_server_roles() {
        let f = Folder::new("[Gmail]/Entw&APw-rfe", &[NameAttribute::Drafts]);
        assert_eq!(f.label, "Entwürfe");
        assert_eq!(f.id, "[Gmail]/Entw&APw-rfe");
        assert_eq!(f.role, Role::Drafts);
        assert_eq!(decode_name("Art &- design"), "Art & design");
        assert_eq!(decode_name("odd&???-"), "odd&???-");
        assert_eq!(Folder::new("Work/Trash", &[]).role, Role::Folder);
    }
    #[test]
    fn oauth_only_responds_to_the_initial_prompt() {
        use imap::Authenticator;
        let auth = Xoauth("me", "token");
        assert_eq!(auth.process(b""), "user=me\x01auth=Bearer token\x01\x01");
        assert_eq!(auth.process(b"failure"), "");
    }
}

#[test]
#[ignore = "run through python3 tests/loopback.py on a private D-Bus session"]
fn loopback_accounts() -> Result<()> {
    use crate::{goa::Client, message::Draft};
    let ports = std::env::var("KITE_TEST_PORTS")?;
    gtk::glib::MainContext::default().block_on(async {
        let client = Client::new().await?;
        let accounts = client.accounts();
        assert_eq!(accounts.len(), 2);
        for account in accounts {
            let imap = account.imap.as_ref().unwrap();
            let smtp = account.smtp.as_ref().unwrap();
            assert_eq!(imap.host, "127.0.0.1");
            assert_eq!(smtp.host, "127.0.0.1");
            assert!(
                ports
                    .split(',')
                    .any(|pair| pair == format!("{}:{}", imap.port, smtp.port))
            );
            let draft = Draft {
                to: "recipient@example.org".into(),
                subject: "Local test".into(),
                text: "Test message".into(),
                ..Draft::default()
            };
            let msg = draft.build(&account.name, &account.email)?;
            let store = Store::new(Remote::new(account));
            store
                .run(move |backend| {
                    let page = backend.page("INBOX", None)?;
                    assert_eq!(page.inbox_unread, Some(1));
                    assert_eq!(page.folders[1].role, Role::Trash);
                    let row = &page.rows[0];
                    assert_eq!(row.subject, "Loopback letter");
                    assert!(row.unread);
                    assert_eq!(
                        backend.open(&row.key)?.text,
                        "Hello from the loopback server."
                    );
                    let mut stale = row.key.clone();
                    stale.validity += 1;
                    assert!(backend.change(&stale, &Change::Star(true)).is_err());
                    backend.change(&row.key, &Change::Star(true))?;
                    backend.change(&row.key, &Change::Move(page.folders[1].id.clone()))?;
                    backend.send(msg)?;
                    Ok(())
                })
                .await?;
        }
        Ok(())
    })
}
