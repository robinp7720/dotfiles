#pragma once

#include <string>
#include <sys/types.h>

// Owned by the Wayland thread. Only the child runs the face PAM stack.
class CFace {
  public:
    static int  authenticate();
    void        start();
    void        stop();
    void        toggle();
    void        password();
    bool        enabled() const;
    bool        scanning() const;
    bool        showInput() const;
    std::string status() const;
    std::string icon() const;

  private:
    enum class State {
        LOCKED,
        SCANNING,
        RETRY,
        PASSWORD
    };
    State     m_state       = State::LOCKED;
    pid_t     m_pid         = -1;
    long long m_started     = 0;
    long long m_sleepOffset = 0;
    long long m_lastWake    = -10000;
    void      tick();
    void      scan();
    void      change(State state);
};

inline CFace g_face;
