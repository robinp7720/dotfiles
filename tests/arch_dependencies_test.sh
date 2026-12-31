#!/usr/bin/env bash
# Exercise the installer without elevating privileges or using the live pacman DB.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/home" TMPDIR="$work/build area" PATH="$work/bin:/usr/bin:/bin"
export LOG="$work/log" INSTALL_TPM_FIDO=0
unset ZSH_CUSTOM
mkdir -p "$HOME" "$work/bin" "$TMPDIR"
installer="$root/install_dependencies.sh"
source "$root/arch/PKGBUILD"
[[ " ${depends[*]} " == *" polkit "* ]]

cat > "$work/bin/stub" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
name="${0##*/}"
echo "$name $*" >> "$LOG"
case "$name" in
  pacman)
    [[ "$1" == -T ]]
    shift
    missing=0
    for dep in "$@"; do
      if [[ "${DB_ERROR:-}" == "$dep" ]]; then exit 1; fi
      if [[ "$dep" == base-devel && -f "$HOME/bootstrap-done" ]]; then continue; fi
      if [[ " ${MISSING:-} " == *" $dep "* ]]; then
        echo "$dep"
        missing=127
      fi
    done
    exit "$missing"
    ;;
  sudo)
    if [[ "${DECLINE:-}" == 1 ]]; then exit 1; fi
    [[ "$*" == "pacman -S --needed base-devel" ]]
    touch "$HOME/bootstrap-done"
    ;;
  makepkg)
    [[ "$PKGDEST" == "$PWD" && "$BUILDDIR" == "$PWD" && "$SRCDEST" == "$PWD" ]]
    [[ "$PWD" == "$TMPDIR"/* && -f PKGBUILD ]]
    [[ "$*" == "--syncdeps --install --needed --clean" ]]
    if [[ "${FAIL_BUILD:-}" == 1 ]]; then exit 8; fi
    ;;
  git)
    [[ "$1" == clone && "${!#}" == "$HOME/.oh-my-zsh" ]]
    mkdir -p "${!#}"
    touch "${!#}/oh-my-zsh.sh"
    ;;
  cargo|rustc) [[ "$*" == --version ]] ;;
  go) [[ "$*" == version ]] ;;
esac
STUB
chmod +x "$work/bin/stub"
for program in pacman sudo makepkg git cargo rustc go; do
  ln -s stub "$work/bin/$program"
done

# One read-only pass diagnoses both package and shell gaps.
if MISSING='hyprwayland-scanner>=0.4 matugen' "$installer" --check >"$work/out" 2>&1; then exit 1; fi
grep -Fxq 'hyprwayland-scanner>=0.4' "$work/out"
grep -Fxq 'matugen' "$work/out"
grep -Fq 'oh-my-zsh.sh' "$work/out"
grep -Fxq "pacman -T ${depends[*]} zsh-autosuggestions" "$LOG"
if grep -Eq '^(sudo|makepkg|git|go) ' "$LOG"; then exit 1; fi
[[ -z "$(ls -A "$HOME")" ]]

# Before any toolchains are installed, decline the first transaction.
mkdir "$work/minimal"
ln -s /usr/bin/{bash,dirname} "$work/minimal/"
ln -s "$work/bin/"{pacman,sudo,makepkg,git} "$work/minimal/"
bootstrap="base-devel rust zsh-autosuggestions tpm2-tss go"
if PATH="$work/minimal" INSTALL_TPM_FIDO=1 DECLINE=1 MISSING="$bootstrap" "$installer"; then exit 1; fi
grep -Fxq "sudo pacman -S --needed $bootstrap" "$LOG"
if grep -Eq '^(makepkg|git) ' "$LOG"; then exit 1; fi

# A local plugin and external toolchains take precedence. No TPM on this run.
export ZSH_CUSTOM="$work/custom plugins"
mkdir -p "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
touch "$ZSH_CUSTOM/plugins/zsh-autosuggestions/zsh-autosuggestions.plugin.zsh"
: > "$LOG"
if DB_ERROR="$pkgname>=$pkgver-$pkgrel" "$installer"; then exit 1; fi
if grep -Eq '^(sudo|makepkg|git) ' "$LOG"; then exit 1; fi
if FAIL_BUILD=1 MISSING="$pkgname>=$pkgver-$pkgrel" "$installer"; then exit 1; fi
[[ -z "$(ls -A "$TMPDIR")" && ! -e "$HOME/.oh-my-zsh" ]]
grep -q '^makepkg ' "$LOG"

: > "$LOG"
# Simulate base-devel becoming available after the bootstrap transaction.
MISSING="base-devel $pkgname>=$pkgver-$pkgrel" "$installer"
grep -Fxq 'sudo pacman -S --needed base-devel' "$LOG"
grep -Fxq "pacman -T ${depends[*]}" "$LOG"
[[ -z "$(ls -A "$TMPDIR")" && -r "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]]

: > "$LOG"
INSTALL_TPM_FIDO=1 "$installer"
grep -Fxq "pacman -T ${depends[*]} tpm2-tss" "$LOG"
grep -Fxq 'go version' "$LOG"
if grep -Eq '^(sudo|makepkg|git) ' "$LOG"; then exit 1; fi
: > "$LOG"
if INSTALL_TPM_FIDO=maybe "$installer" 2>/dev/null; then exit 1; fi
if "$installer" --check extra 2>/dev/null; then exit 1; fi
[[ ! -s "$LOG" ]]
echo "Arch dependency checks, bootstrap, staging cleanup and reruns passed."
