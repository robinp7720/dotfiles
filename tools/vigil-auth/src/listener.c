// libpolkit-agent's GObject subclass vtable isn't exposed by gtk-rs.
// Keep registration and GTask ownership here, on GTK's main context.
#define POLKIT_AGENT_I_KNOW_API_IS_SUBJECT_TO_CHANGE
#include <polkitagent/polkitagent.h>
#include <unistd.h>

typedef struct { PolkitAgentListener parent; } VigilListener;
typedef struct { PolkitAgentListenerClass parent; } VigilListenerClass;
G_DEFINE_TYPE(VigilListener, vigil_listener, POLKIT_AGENT_TYPE_LISTENER)

extern void show_request(GTask *, GCancellable *, const char *, const char *,
                         const char *, const char *, GList *);

static void begin(PolkitAgentListener *listener, const char *action,
                  const char *message, const char *icon G_GNUC_UNUSED, PolkitDetails *details,
                  const char *cookie, GList *identities, GCancellable *cancel,
                  GAsyncReadyCallback callback, gpointer data) {
    GTask *task = g_task_new(listener, cancel, callback, data);
    // Use Polkit's cancellation domain even if the caller cancelled first.
    g_task_set_check_cancellable(task, FALSE);
    g_task_set_task_data(task, g_strdup(cookie), g_free);
    show_request(task, cancel, action, message,
                 polkit_details_lookup(details, "program"),
                 polkit_details_lookup(details, "command_line"), identities);
    g_object_unref(task);
}

static gboolean finish(PolkitAgentListener *listener G_GNUC_UNUSED, GAsyncResult *result, GError **error) {
    return g_task_propagate_boolean(G_TASK(result), error);
}

static void vigil_listener_class_init(VigilListenerClass *klass) {
    klass->parent.initiate_authentication = begin;
    klass->parent.initiate_authentication_finish = finish;
}

static void vigil_listener_init(VigilListener *listener G_GNUC_UNUSED) {}

gpointer register_listener(GError **error) {
    const char *id = g_getenv("XDG_SESSION_ID");
    PolkitSubject *subject = id && *id ? polkit_unix_session_new(id)
        : polkit_unix_session_new_for_process_sync(getpid(), NULL, error);
    if (!subject)
        return NULL;
    PolkitAgentListener *listener = g_object_new(vigil_listener_get_type(), NULL);
    gpointer handle = polkit_agent_listener_register(listener,
        POLKIT_AGENT_REGISTER_FLAGS_NONE, subject, NULL, NULL, error);
    g_object_unref(subject);
    g_object_unref(listener);
    return handle;
}

const char *user_name(PolkitIdentity *identity) {
    return POLKIT_IS_UNIX_USER(identity)
        ? polkit_unix_user_get_name(POLKIT_UNIX_USER(identity)) : NULL;
}

PolkitAgentSession *new_session(GTask *task, PolkitIdentity *identity) {
    return polkit_agent_session_new(identity, g_task_get_task_data(task));
}

void complete_request(GTask *task, gboolean cancelled) {
    if (cancelled)
        g_task_return_new_error(task, POLKIT_ERROR, POLKIT_ERROR_CANCELLED, "Cancelled");
    else
        g_task_return_boolean(task, TRUE);
}
