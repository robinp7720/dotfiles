#include "Face.hpp"
#include "Auth.hpp"
#include "../config/ConfigManager.hpp"
#include "../core/hyprlock.hpp"
#include "../helpers/Log.hpp"
#include "../helpers/MiscFunctions.hpp"

#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdlib>
#include <filesystem>
#include <security/pam_appl.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

static constexpr int    MATCH         = 42; // Ordinary exit, exec failure and signals must never unlock.
static std::atomic_bool wakeRequested = false;
static_assert(std::atomic_bool::is_always_lock_free);

static long long millis(clockid_t clock) {
    timespec ts{};
    clock_gettime(clock, &ts);
    return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000;
}

// Howdy may send informational notices. Never supply a token to this service.
static int notices(int n, const pam_message** messages, pam_response** replies, void*) {
    *replies = nullptr;
    if (n <= 0 || n > PAM_MAX_NUM_MSG)
        return PAM_CONV_ERR;
    for (int i = 0; i < n; ++i) {
        if (messages[i]->msg_style != PAM_TEXT_INFO && messages[i]->msg_style != PAM_ERROR_MSG)
            return PAM_CONV_ERR;
    }
    *replies = static_cast<pam_response*>(calloc(n, sizeof(pam_response)));
    return *replies ? PAM_SUCCESS : PAM_BUF_ERR;
}

int CFace::authenticate() {
    // Don't let PAM fall back to the "other" service on an unconfigured host.
    if (!std::filesystem::is_regular_file("/etc/pam.d/hyprlock-face"))
        return EXIT_FAILURE;

    const auto USER = getUsernameForCurrentUid();
    if (USER.empty())
        return EXIT_FAILURE;
    pam_handle_t*  handle = nullptr;
    const pam_conv CONV{notices, nullptr};
    int            result = pam_start("hyprlock-face", USER.c_str(), &CONV, &handle);
    if (result != PAM_SUCCESS)
        return EXIT_FAILURE;
    result = pam_authenticate(handle, PAM_DISALLOW_NULL_AUTHTOK);
    if (result == PAM_SUCCESS)
        result = pam_acct_mgmt(handle, 0);
    const int END = pam_end(handle, result);
    return result == PAM_SUCCESS && END == PAM_SUCCESS ? MATCH : EXIT_FAILURE;
}

bool CFace::enabled() const {
    static const auto ENABLED = g_pConfigManager->getValue<Hyprlang::INT>("auth:face:enabled");
    return *ENABLED;
}

bool CFace::scanning() const {
    return m_state == State::SCANNING;
}

void CFace::start() {
    if (!enabled())
        return;
    // A display wake can only request a fresh check. Do no work in the signal handler.
    struct sigaction action{};
    action.sa_handler = [](int) { wakeRequested.store(true); };
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    sigaction(SIGURG, &action, nullptr);
    tick();
}

void CFace::stop() {
    if (m_pid <= 0)
        return;
    // The dedicated process group includes Howdy's camera subprocess.
    kill(-m_pid, SIGKILL);
    while (waitpid(m_pid, nullptr, 0) < 0 && errno == EINTR) {
        ;
    }
    m_pid = -1;
}

void CFace::change(State state) {
    if (m_state == state)
        return;
    m_state = state;
    g_pHyprlock->enqueueForceUpdateTimers();
    g_pHyprlock->renderAllOutputs();
}

void CFace::password() {
    if (!enabled())
        return;
    wakeRequested.store(false);
    stop();
    change(State::PASSWORD);
}

void CFace::toggle() {
    if (scanning())
        password();
    else
        scan();
}

void CFace::scan() {
    if (!enabled() || m_pid > 0 || !g_pHyprlock->isLockAquired() || g_pHyprlock->isFadingOutOrTerminating() || g_pHyprlock->getPasswordBufferLen() || !g_pAuth->canScan())
        return;

    posix_spawnattr_t attr{};
    if (posix_spawnattr_init(&attr) != 0) {
        change(State::RETRY);
        return;
    }
    char       name[]  = "hyprlock-face";
    char       check[] = "--face-check";
    char*      args[]  = {name, check, nullptr};
    pid_t      child   = -1;
    const bool STARTED = posix_spawnattr_setpgroup(&attr, 0) == 0 && posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP) == 0 &&
        posix_spawn(&child, "/proc/self/exe", nullptr, &attr, args, environ) == 0;
    posix_spawnattr_destroy(&attr);
    if (!STARTED) {
        change(State::RETRY);
        return;
    }
    m_pid         = child;
    m_started     = millis(CLOCK_BOOTTIME);
    m_sleepOffset = m_started - millis(CLOCK_MONOTONIC);
    change(State::SCANNING);
}

void CFace::tick() {
    if (g_pHyprlock->isFadingOutOrTerminating()) {
        stop();
        return;
    }
    const auto NOW = millis(CLOCK_BOOTTIME);
    // Discard a result from before suspend even if the wake hook is late.
    if (scanning() && (NOW - m_started > 10000 || NOW - millis(CLOCK_MONOTONIC) - m_sleepOffset > 100)) {
        stop();
        change(State::RETRY);
    }
    if (wakeRequested.exchange(false) && NOW - m_lastWake > 2000) {
        m_lastWake = NOW;
        scan();
    }
    if (scanning()) {
        int         status = 0;
        const pid_t PID    = waitpid(m_pid, &status, WNOHANG);
        if (PID > 0 || (PID == -1 && errno != EINTR)) {
            m_pid = -1;
            if (PID > 0 && WIFEXITED(status) && WEXITSTATUS(status) == MATCH && g_pAuth->canScan() && !g_pHyprlock->getPasswordBufferLen()) {
                g_pHyprlock->fadeOutAndUnlock();
                return;
            }
            change(State::RETRY);
        }
    }
    g_pHyprlock->addTimer(std::chrono::milliseconds(scanning() ? 60 : 220), [](auto, auto) { g_face.tick(); }, nullptr);
}

// The input and the face icon occupy the same slot. Decide at draw time so
// the first keystroke never has to wait for an asynchronous label update.
bool CFace::showInput() const {
    return !scanning() && (g_pHyprlock->getPasswordBufferLen() || g_pAuth->checkWaiting() || g_pAuth->m_bDisplayFailText || !g_pAuth->canScan());
}

std::string CFace::status() const {
    if (scanning())
        return "<b>Looking for you…</b>\n<small>Use password</small>";
    if (g_pAuth->m_bDisplayFailText)
        return "Try again";
    if (g_pAuth->checkWaiting())
        return "Verifying password";
    if (g_pHyprlock->getPasswordBufferLen())
        return g_pHyprlock->m_bCapsLock ? "<b>Caps Lock is on</b>\n<small>Press Enter to unlock</small>" : "<b>Press Enter to unlock</b>\n<small>Esc to clear</small>";
    if (!g_pAuth->canScan())
        return "Press Enter to continue";
    if (g_pHyprlock->m_bCapsLock)
        return "<b>Caps Lock is on</b>\n<small>Enter for face unlock</small>";
    if (m_state == State::RETRY)
        return "<b>Face scan ended</b>\n<small>Press Enter to retry</small>";
    return "<b>Press Enter for face unlock</b>\n<small>or start typing</small>";
}

std::string CFace::icon() const {
    if (!scanning())
        return m_state == State::RETRY ? "󰑓" : "󰱻";
    const auto PHASE = (millis(CLOCK_MONOTONIC) / 120) % 12;
    const auto ALPHA = 100 - 6 * std::abs(6 - PHASE);
    return "<span alpha=\"" + std::to_string(ALPHA) + "%\">󰱻</span>";
}
