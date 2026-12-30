#!/usr/bin/env bash
set -euo pipefail
# Deactivate releases the seat. The final quit is asynchronous with respect to greetd.
report_mode() {
  local f
  for f in /sys/kernel/debug/dri/*/state; do
    if [[ -r "$f" ]]; then
      printf '%s display state\n' "$1"
      grep -E '^(crtc|connector)|^[[:space:]]+(mode:|active=)' "$f" || :
      break
    fi
  done
}
case "$1" in
  park)
    report_mode splash
    if timeout -k 1 2 plymouth deactivate; then
      touch /run/odyssey/parked
      printf 'Plymouth deactivated. Waiting for the greeter frame.\n'
    else
      echo 'Using the stock Plymouth quit path.'
    fi ;;
  finish)
    # Only test for existence. Never read or execute data supplied by the greeter.
    for ((i=0;i<140;i++)); do
      if [[ -f /run/user/965/odyssey-panel ]]; then
        echo 'GTK panel ready.'
        break
      fi
      sleep .05
    done
    if ((i==140)); then echo 'Panel timeout. Releasing splash.'; fi
    timeout -k 1 2 plymouth quit --retain-splash || :
    report_mode greeter
    if [[ -r /run/odyssey-plymouth.log ]]; then
      grep -E "Loading boot splash theme|Could not start default splash|Trying .*splash|[Pp]ixel display added|[Nn]ew root mounted" /run/odyssey-plymouth.log || :
    fi
    # Observe the gap independently of login, even if debugfs is unavailable.
    /usr/bin/python -I -S -u /run/odyssey/observe.py || : ;;
esac
