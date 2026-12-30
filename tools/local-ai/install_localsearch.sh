#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(realpath "$0")")"
fork="$(realpath ../localsearch)"
model="${XDG_DATA_HOME:-$HOME/.local/share}/local-ai/search"
units="$HOME/.config/systemd/user"
bin="$HOME/.local/bin"
lib="$HOME/.local/libexec/localsearch-npu"
dropin="$units/localsearch-3.service.d/50-semantic.conf"

if [[ ! -f "$fork/src/indexer/tracker-semantic.c" ]]; then
  echo 'Initialize the tools/localsearch submodule first.' >&2
  exit 1
fi
if [[ ! -f "$model/openvino/openvino_model_qint8_quantized.bin" ]]; then
  echo 'Run tools/local-ai/install.sh to download the model.' >&2
  exit 1
fi
if [[ -e "$bin/localsearch" && "$(readlink "$bin/localsearch" || true)" != "$lib/localsearch" ]]; then
  echo "Existing unmanaged executable at $bin/localsearch" >&2
  exit 1
fi

cd "$fork"
setup_args=()
if [[ -f build/meson-private/coredata.dat ]]; then
  setup_args+=(--reconfigure)
fi
meson setup "${setup_args[@]}" build --prefix=/usr --libexecdir=lib --buildtype=release \
  -Dsemantic=true -Dman=false -Dfunctional_tests=false -Dsandbox_tests=false --wrap-mode=nofallback
ninja -C build src/indexer/localsearch-3 src/cli/localsearch
LOCALSEARCH_MODEL="$model" python tests/semantic.py

mkdir -p "$bin" "$lib" "$(dirname "$dropin")"
for path in src/indexer/localsearch-3 src/cli/localsearch; do
  install -m755 "build/$path" "$lib/${path##*/}.new"
  mv -f "$lib/${path##*/}.new" "$lib/${path##*/}"
done
ln -sfn "$model" "$lib/model"
ln -sfn "$lib/localsearch" "$bin/localsearch"
cat > "$dropin" <<'UNIT'
[Service]
Environment=LOCALSEARCH_MODEL=%h/.local/libexec/localsearch-npu/model
ExecStart=
ExecStart=%h/.local/libexec/localsearch-npu/localsearch-3
UNIT

if [[ -n "${XDG_SESSION_ID:-}" ]] && [[ "$(loginctl show-session "$XDG_SESSION_ID" -p Class --value)" == user ]]; then
  systemctl --user set-environment XDG_SESSION_CLASS=user
fi
systemctl --user daemon-reload
if ! systemctl --user restart localsearch-3.service ||
   ! "$bin/localsearch" search --semantic --limit 1 "installation test" >/dev/null; then
  mv "$dropin" "$dropin.disabled"
  unlink "$bin/localsearch"
  systemctl --user daemon-reload
  systemctl --user restart localsearch-3.service
  echo 'Restored the system LocalSearch daemon after startup failed.' >&2
  exit 1
fi

# Retire the timer and links left by the former Python/SQLite indexer.
if [[ "$(readlink "$units/local-ai-index.timer" || true)" == "$OLDPWD/local-ai-index.timer" ]]; then
  systemctl --user stop local-ai-index.timer || true
  systemctl --user disable local-ai-index.timer
  systemctl --user stop local-ai-index.service || true
  for unit in local-ai-index.service local-ai-index.timer; do
    if [[ "$(readlink "$units/$unit" || true)" == "$OLDPWD/$unit" ]]; then
      unlink "$units/$unit"
    fi
  done
  systemctl --user daemon-reload
fi
