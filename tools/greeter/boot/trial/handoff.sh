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
    # Prepare fbcon while Plymouth still owns scanout. Never hold up login on failure.
    timeout -k 1 1 /usr/bin/python -I -S -u /run/odyssey/observe.py --splash || :
    if timeout -k 1 2 plymouth deactivate; then
      touch /run/odyssey/parked
      printf 'Plymouth deactivated. Waiting for the greeter frame.\n'
    else
      echo 'Using the stock Plymouth quit path.'
    fi ;;
  finish|static)
    /usr/bin/python -I -S -u /run/odyssey/observe.py --trace-greeter &
    # Only test for existence. Never read or execute data supplied by the greeter.
    for ((i=0;i<140;i++)); do
      if [[ -f /run/user/965/odyssey-panel ]]; then
        echo 'GTK panel ready.'
        break
      fi
      sleep .05
    done
    if ((i==140)); then echo 'Panel timeout.'; fi
    if [[ $1 == finish ]]; then
      timeout -k 1 2 plymouth quit --retain-splash || :
    fi
    report_mode greeter
    # Observe the gap independently of login, even if debugfs is unavailable.
    /usr/bin/python -I -S -u /run/odyssey/observe.py || : ;;
esac
