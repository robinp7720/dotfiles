//! All GObject pointers passed from the listener are borrowed for the callback.
//! Hold references only for the lifetime of this request. The cookie stays in C.
use gtk4::{
    gio,
    glib::{self, Object, translate::*},
    prelude::*,
};
use std::ffi::{CStr, c_char, c_void};
use std::ptr;

type Obj = *mut glib::gobject_ffi::GObject;
unsafe extern "C" {
    fn register_listener(error: *mut *mut glib::ffi::GError) -> *mut c_void;
    fn polkit_agent_listener_unregister(handle: *mut c_void);
    fn user_name(identity: Obj) -> *const c_char;
    fn new_session(task: Obj, identity: Obj) -> Obj;
    fn complete_request(task: Obj, cancelled: i32);
    fn polkit_agent_session_initiate(session: Obj);
    fn polkit_agent_session_cancel(session: Obj);
    fn polkit_agent_session_response(session: Obj, response: *const c_char);
}

pub struct Registration(*mut c_void);

impl Registration {
    pub fn new() -> Result<Self, glib::Error> {
        unsafe {
            let mut error = ptr::null_mut();
            let handle = register_listener(&mut error);
            if handle.is_null() {
                Err(from_glib_full(error))
            } else {
                Ok(Self(handle))
            }
        }
    }
}

impl Drop for Registration {
    fn drop(&mut self) {
        unsafe { polkit_agent_listener_unregister(self.0) }
    }
}

pub struct Request {
    task: Object,
    identities: Vec<Object>,
    pub users: Vec<String>,
    pub cancel: gio::Cancellable,
    pub message: String,
    pub details: String,
}

impl Request {
    pub fn session(&self, index: usize) -> Session {
        unsafe {
            Session(from_glib_full(new_session(
                self.task.as_ptr(),
                self.identities[index].as_ptr(),
            )))
        }
    }

    pub fn complete(&self, cancelled: bool) {
        unsafe { complete_request(self.task.as_ptr(), cancelled.into()) }
    }
}

#[derive(Clone, PartialEq)]
pub struct Session(pub Object);

impl Session {
    pub fn start(&self) {
        unsafe { polkit_agent_session_initiate(self.0.as_ptr()) }
    }

    pub fn cancel(&self) {
        unsafe { polkit_agent_session_cancel(self.0.as_ptr()) }
    }

    pub fn choose_method(&self, face: bool) {
        let response = if face { c"y" } else { c"n" };
        unsafe { polkit_agent_session_response(self.0.as_ptr(), response.as_ptr()) }
    }

    pub fn respond(&self, entry: &gtk4::Entry) {
        // Borrow the password buffer only for Polkit's synchronous response call.
        unsafe {
            let text = gtk4::ffi::gtk_entry_buffer_get_text(entry.buffer().as_ptr());
            polkit_agent_session_response(self.0.as_ptr(), text);
        }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn show_request(
    task: Obj,
    cancel: *mut gio::ffi::GCancellable,
    action: *const c_char,
    message: *const c_char,
    program: *const c_char,
    command: *const c_char,
    mut list: *mut glib::ffi::GList,
) {
    unsafe {
        let text = |s: *const c_char| {
            if s.is_null() {
                String::new()
            } else {
                CStr::from_ptr(s).to_string_lossy().into_owned()
            }
        };
        let mut users = vec![];
        let mut identities = vec![];
        while !list.is_null() {
            let identity: Obj = (*list).data.cast();
            let name = text(user_name(identity));
            if !name.is_empty() {
                users.push(name);
                identities.push(from_glib_none(identity));
            }
            list = (*list).next;
        }
        let details = [text(action), text(program), text(command)]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n");
        super::present(Request {
            task: from_glib_none(task),
            cancel: Option::<gio::Cancellable>::from_glib_none(cancel).unwrap_or_default(),
            users,
            identities,
            message: text(message),
            details,
        });
    }
}
