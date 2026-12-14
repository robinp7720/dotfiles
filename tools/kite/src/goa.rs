//! The native GOA client owns the account list and provider dialogs. Only the
//! thread-safe GDBus proxies for credential requests travel to the mail worker.
use anyhow::{Context, Result, bail, ensure};
use glib::translate::*;
use gtk::{gio, glib, prelude::*};
use std::ffi::{CString, c_char, c_void};
use std::ptr;
use zeroize::Zeroizing;

#[derive(Clone, PartialEq)]
pub struct Server {
    pub host: String,
    pub port: u16,
    pub implicit_tls: bool,
    pub user: String,
    pub auth: Auth,
}

#[derive(Clone, PartialEq)]
pub enum Auth {
    None,
    Password(gio::DBusProxy),
    OAuth2(gio::DBusProxy),
}

impl Auth {
    pub fn secret(&self, key: &str) -> Result<Zeroizing<String>> {
        let (proxy, method, params) = match self {
            Self::None => bail!("This account has no authentication method."),
            Self::OAuth2(proxy) => (proxy, "GetAccessToken", None),
            Self::Password(proxy) => (proxy, "GetPassword", Some((key,).to_variant())),
        };
        let response = proxy
            .call_sync(
                method,
                params.as_ref(),
                gio::DBusCallFlags::NONE,
                30_000,
                gio::Cancellable::NONE,
            )
            .context("Sign in again in GNOME Online Accounts.")?;
        let secret = response.child_get::<String>(0);
        ensure!(!secret.is_empty(), "GNOME returned an empty credential.");
        Ok(Zeroizing::new(secret))
    }
}

#[derive(Clone, PartialEq)]
pub struct Account {
    pub path: String,
    pub provider: String,
    pub name: String,
    pub email: String,
    pub imap: Result<Server, String>,
    pub smtp: Result<Server, String>,
}

fn interface(object: &gio::DBusObject, name: &str) -> Option<gio::DBusProxy> {
    DBusObjectExt::interface(object, &format!("org.gnome.OnlineAccounts.{name}"))?
        .downcast()
        .ok()
}

fn property<T: FromVariant + Default>(proxy: &gio::DBusProxy, key: &str) -> T {
    proxy
        .cached_property(key)
        .and_then(|v| v.get())
        .unwrap_or_default()
}

fn endpoint(host: &str, ssl: bool, starttls: bool, smtp: bool) -> Result<(String, u16)> {
    ensure!(ssl || starttls, "Enable TLS or STARTTLS for this account.");
    ensure!(!host.trim().is_empty(), "No server address was supplied.");
    let port = match (smtp, ssl) {
        (false, true) => 993,
        (false, false) => 143,
        (true, true) => 465,
        (true, false) => 587,
    };
    let address = gio::NetworkAddress::parse(host, port)?;
    Ok((address.hostname().to_string(), address.port()))
}

fn account(object: gio::DBusObject) -> Option<Account> {
    let identity = interface(&object, "Account")?;
    let provider: String = property(&identity, "ProviderType");
    let mail = interface(&object, "Mail");
    if mail.is_none() && !matches!(provider.as_str(), "google" | "imap_smtp") {
        return None;
    }
    let email = mail
        .as_ref()
        .map(|m| property::<String>(m, "EmailAddress"))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| property(&identity, "PresentationIdentity"));
    let name = mail
        .as_ref()
        .map(|m| property(m, "Name"))
        .unwrap_or_default();
    let server = |smtp| -> Result<Server> {
        ensure!(
            !property::<bool>(&identity, "MailDisabled"),
            "Enable Mail in GNOME Online Accounts."
        );
        ensure!(
            !property::<bool>(&identity, "AttentionNeeded"),
            "Sign in again in GNOME Online Accounts."
        );
        let mail = mail
            .as_ref()
            .context("Enable Mail in GNOME Online Accounts.")?;
        let prefix = if smtp { "Smtp" } else { "Imap" };
        let flag = |key| property::<bool>(mail, &format!("{prefix}{key}"));
        let string = |key| property::<String>(mail, &format!("{prefix}{key}"));
        ensure!(
            flag("Supported"),
            "This provider does not offer {}.",
            prefix.to_uppercase()
        );
        let implicit_tls = flag("UseSsl");
        let (host, port) = endpoint(&string("Host"), implicit_tls, flag("UseTls"), smtp)?;
        let auth = if smtp && !flag("UseAuth") {
            Auth::None
        } else if let Some(proxy) = interface(&object, "OAuth2Based") {
            Auth::OAuth2(proxy)
        } else {
            Auth::Password(
                interface(&object, "PasswordBased").context("No supported sign-in method.")?,
            )
        };
        let mut user = string("UserName");
        if user.is_empty() {
            user = email.clone();
        }
        Ok(Server {
            host,
            port,
            user,
            implicit_tls,
            auth,
        })
    };
    Some(Account {
        path: object.object_path().into(),
        provider,
        name,
        imap: server(false).map_err(|e| e.to_string()),
        smtp: server(true).map_err(|e| e.to_string()),
        email,
    })
}

// libgoa-backend has no introspection bindings. Keep the small GTK 4 ABI
// surface here and let glib own references and deliver async completions.
type Object = *mut glib::gobject_ffi::GObject;
type Ready = gio::ffi::GAsyncReadyCallback;
type AsyncResult = *mut gio::ffi::GAsyncResult;
type ErrorOut = *mut *mut glib::ffi::GError;
unsafe extern "C" {
    fn goa_client_get_type() -> glib::ffi::GType;
    fn goa_client_get_object_manager(client: Object) -> *mut gio::ffi::GDBusObjectManager;
    fn goa_provider_get_for_provider_type(kind: *const c_char) -> Object;
    fn goa_provider_add_account(
        provider: Object,
        client: Object,
        parent: *mut gtk::ffi::GtkWidget,
        cancel: *mut gio::ffi::GCancellable,
        callback: Ready,
        data: *mut c_void,
    );
    fn goa_provider_add_account_finish(
        provider: Object,
        result: AsyncResult,
        error: ErrorOut,
    ) -> Object;
    fn goa_provider_show_account(
        provider: Object,
        client: Object,
        account: *mut gio::ffi::GDBusObject,
        parent: *mut gtk::ffi::GtkWidget,
        cancel: *mut gio::ffi::GCancellable,
        callback: Ready,
        data: *mut c_void,
    );
    fn goa_provider_show_account_finish(
        provider: Object,
        result: AsyncResult,
        error: ErrorOut,
    ) -> glib::ffi::gboolean;
    fn goa_error_quark() -> glib::ffi::GQuark;
}

#[derive(Clone)]
pub struct Client(glib::Object);

impl Client {
    pub async fn new() -> Result<Self> {
        let ty = unsafe { from_glib(goa_client_get_type()) };
        Ok(Self(
            gio::AsyncInitable::with_type_future(ty, glib::Priority::DEFAULT).await?,
        ))
    }

    fn manager(&self) -> gio::DBusObjectManager {
        unsafe { from_glib_none(goa_client_get_object_manager(self.0.as_ptr())) }
    }

    pub fn accounts(&self) -> Vec<Account> {
        let mut accounts: Vec<_> = self
            .manager()
            .objects()
            .into_iter()
            .filter_map(account)
            .collect();
        accounts.sort_by(|a, b| a.email.cmp(&b.email));
        accounts
    }

    pub fn watch(&self, changed: impl Fn() + Clone + 'static) {
        for signal in ["account-added", "account-removed", "account-changed"] {
            let changed = changed.clone();
            self.0.connect_local(signal, false, move |_| {
                changed();
                None
            });
        }
    }

    pub async fn dialog(
        &self,
        parent: &adw::ApplicationWindow,
        kind: &str,
        path: Option<&str>,
    ) -> Result<()> {
        let kind = CString::new(kind)?;
        let provider: glib::Object = unsafe {
            Option::<glib::Object>::from_glib_full(goa_provider_get_for_provider_type(
                kind.as_ptr(),
            ))
            .context("This provider is unavailable in GNOME Online Accounts.")?
        };
        let account = path
            .map(|p| self.manager().object(p).context("Account was removed."))
            .transpose()?;
        let (tx, rx) = async_channel::bounded::<gio::AsyncResult>(1);
        unsafe extern "C" fn ready(_: Object, result: AsyncResult, data: *mut c_void) {
            // GAsyncReadyCallback runs once on this same main context.
            let tx =
                unsafe { Box::from_raw(data.cast::<async_channel::Sender<gio::AsyncResult>>()) };
            let _ = tx.try_send(unsafe { from_glib_none(result) });
        }
        let data = Box::into_raw(Box::new(tx)).cast();
        let widget = parent.upcast_ref::<gtk::Widget>().as_ptr();
        unsafe {
            if let Some(obj) = &account {
                goa_provider_show_account(
                    provider.as_ptr(),
                    self.0.as_ptr(),
                    obj.as_ptr(),
                    widget,
                    ptr::null_mut(),
                    Some(ready),
                    data,
                );
            } else {
                goa_provider_add_account(
                    provider.as_ptr(),
                    self.0.as_ptr(),
                    widget,
                    ptr::null_mut(),
                    Some(ready),
                    data,
                );
            }
        }
        let result = rx.recv().await?;
        let mut error = ptr::null_mut();
        unsafe {
            if account.is_some() {
                goa_provider_show_account_finish(provider.as_ptr(), result.as_ptr(), &mut error);
            } else {
                let added =
                    goa_provider_add_account_finish(provider.as_ptr(), result.as_ptr(), &mut error);
                let _: Option<glib::Object> = from_glib_full(added);
            }
            if !error.is_null() {
                // GOA_ERROR_DIALOG_DISMISSED
                let dismissed = (*error).domain == goa_error_quark() && (*error).code == 2;
                let error: glib::Error = from_glib_full(error);
                if !dismissed && !error.matches(gio::IOErrorEnum::Cancelled) {
                    return Err(error.into());
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn encrypted_endpoints_and_port_overrides() {
        for (host, ssl, smtp, expected, port) in [
            ("imap.example.org", true, false, "imap.example.org", 993),
            ("example.org", false, false, "example.org", 143),
            ("smtp.example.org", true, true, "smtp.example.org", 465),
            ("example.org", false, true, "example.org", 587),
            ("[::1]:444", true, false, "::1", 444),
            (
                "smtp.example.org:2525",
                false,
                true,
                "smtp.example.org",
                2525,
            ),
        ] {
            assert_eq!(
                endpoint(host, ssl, !ssl, smtp).unwrap(),
                (expected.to_owned(), port)
            );
        }
        assert!(endpoint("insecure.example.org", false, false, false).is_err());
    }
}
