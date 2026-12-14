# Kite Mail

Kite is a GTK 4 mail client for GNOME Online Accounts. Open **Kite Mail** in the launcher or run `kite-mail`. To explore without connecting an account, run `kite-mail --demo`. Sending in the sample inbox places a copy in its in-memory Sent folder. Leaving the preview clears it.

![Kite Mail showing the sample inbox and an illustrated attachment](docs/inbox.png)

## Accounts

Kite detects accounts that offer IMAP through the [GNOME Online Accounts Mail interface](https://gnome.pages.gitlab.gnome.org/gnome-online-accounts/dbus-org.gnome.OnlineAccounts.Mail.html). For a new account, choose **Google** or **IMAP and SMTP**. GNOME handles sign-in and stores credentials. The account button at the bottom of the sidebar lets you switch accounts or open GNOME’s settings for one. Changes there affect other apps that use the account.

Kite requests OAuth tokens or separate IMAP and SMTP passwords as needed. Connections require certificate verification and either implicit TLS or STARTTLS. Sending requires an SMTP service. Accounts that only expose Exchange or Microsoft Graph are unsupported.

## Using the inbox

- At smaller widths, open the sidebar with the folder toggle and use the back arrow to return to the message list.
- Refresh to check for mail. **Load older messages** adds another 50 messages. Search, Unread and Starred filter loaded messages in the current folder. Search covers names, addresses, subjects and previews.
- Reading leaves the unread flag unchanged. Use the envelope to change it. Archive and Trash move mail into the corresponding server folders when available. Moving requires IMAP MOVE.
- The reader shows plain text, converts HTML to text and fetches no remote images. Select an attachment to save it. The message size limit is 32 MiB, including encoded attachments.
- Write plain-text mail with up to 20 MiB of attachments. Reply honors Reply-To and includes the original message ID. Forward includes attachments. The composer asks before discarding edits. It does not save drafts or maintain an offline cache.

| Shortcut | Action |
| --- | --- |
| Ctrl+N | Compose |
| Ctrl+F | Focus search |
| Ctrl+R | Refresh |
| Alt+Up / Alt+Down | Newer / older message |
| Escape | Clear search or dismiss a dialog |

## Build and test

On Arch, install Rust, `pkgconf`, `gtk4`, `libadwaita`, `adwaita-icon-theme`, `librsvg`, `gnome-online-accounts` and `openssl`. For real accounts, use a session bus and a Secret Service provider such as GNOME Keyring. The repository’s `setup.sh` builds the release binary and links it, the desktop entry and icon into the user profile. To run just Kite from this directory, use

```sh
cargo run --locked --release -- --demo
```

The loopback test needs Python with `dbus-python` and PyGObject, `dbus-run-session` and the OpenSSL command-line tools. It runs the native GOA client against a private D-Bus service and local TLS mail servers. The servers verify the credentials, selected messages and submitted mail for both authentication methods.

```sh
cargo test --locked
python3 tests/loopback.py
cargo clippy --locked --all-targets -- -D warnings
desktop-file-validate data/io.github.robinp7720.Kite.desktop
```
