#!/usr/bin/env bash

set -euo pipefail

# These desktop fixtures contain no TPM hardware or authenticator checkout.
export INSTALL_TPM_FIDO=0
# Keep desktop entries and icons under the fixture HOME, even with a custom XDG prefix.
unset XDG_CONFIG_HOME XDG_DATA_HOME

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

require_fixed() {
  local needle="$1"
  local path="$2"

  if ! grep -Fq -- "$needle" "$ROOT/$path"; then
    printf 'missing required text in %s: %s\n' "$path" "$needle" >&2
    exit 1
  fi
}

reject_fixed() {
  local needle="$1"
  local path="$2"

  local -a paths=("$ROOT/$path")
  if [[ "$path" == "tools/bar/src/ui/control_center.rs" ]]; then
    paths+=("$ROOT"/tools/bar/src/ui/control_center/*.rs)
  fi
  if grep -Fq -- "$needle" "${paths[@]}"; then
    printf 'unexpected text in %s: %s\n' "$path" "$needle" >&2
    exit 1
  fi
}

require_path() {
  local path="$1"

  if [[ ! -e "$ROOT/$path" ]]; then
    printf 'missing required path: %s\n' "$path" >&2
    exit 1
  fi
}

require_order() {
  local first="$1"
  local second="$2"
  local path="$3"
  local first_line
  local second_line

  first_line="$(grep -Fn -- "$first" "$ROOT/$path" | tail -n 1 | cut -d: -f1)"
  second_line="$(grep -Fn -- "$second" "$ROOT/$path" | head -n 1 | cut -d: -f1)"

  if [[ -z "$first_line" || -z "$second_line" ]]; then
    printf 'missing ordered text in %s: %s / %s\n' "$path" "$first" "$second" >&2
    exit 1
  fi

  if (( second_line <= first_line )); then
    printf 'unexpected ordering in %s: %s must appear before %s\n' "$path" "$first" "$second" >&2
    exit 1
  fi
}

make_setup_fixture() {
  local repo_root="$1"

  mkdir -p "$repo_root"
  cp "$ROOT/setup.sh" "$repo_root/setup.sh"
  touch "$repo_root/zshrc"
  mkdir -p \
    "$repo_root/scripts" \
    "$repo_root/systemd/user" \
    "$repo_root/tools/bar/target/release" \
    "$repo_root/tools/launcher/target/release" \
    "$repo_root/tools/kite/target/release" \
    "$repo_root/tools/settings/target/release" \
    "$repo_root/tools/tv-mode/target/release" \
    "$repo_root/tools/greeter/target/release" \
    "$repo_root/tools/wallpaper-adapter/target/release" \
    "$repo_root/tools/hypr-swipe-events" \
    "$repo_root/nwg-hello" \
    "$repo_root/hypr/hyprland-config" \
    "$repo_root/hypr/monitor_layouts" \
    "$repo_root/matugen/templates" \
    "$repo_root/greetd"

  cp -r "$ROOT/tools/kite/data" "$repo_root/tools/kite/data"
  cp -r "$ROOT/tools/settings/data" "$repo_root/tools/settings/data"
  cp "$ROOT/scripts/setup_common.sh" "$repo_root/scripts/"
  cp "$ROOT/scripts/configure_luma_wallpapers.sh" "$repo_root/scripts/configure_luma_wallpapers.sh"

  # Desktop link tests stub the native builds exercised by setup_build_test.sh.
  local script
  for script in build_greeter_handoff.sh install_hyprland_plugins.sh awww_wallpaper_watcher.sh; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$repo_root/scripts/$script"
    chmod +x "$repo_root/scripts/$script"
  done

  touch \
    "$repo_root/scripts/launch_kitty.sh" \
    "$repo_root/scripts/preview.sh" \
    "$repo_root/tools/bar/Cargo.toml" \
    "$repo_root/tools/launcher/Cargo.toml" \
    "$repo_root/tools/kite/Cargo.toml" \
    "$repo_root/tools/settings/Cargo.toml" \
    "$repo_root/tools/settings/target/release/shell-settings" \
    "$repo_root/tools/kite/target/release/kite-mail" \
    "$repo_root/tools/tv-mode/Cargo.toml" \
    "$repo_root/tools/greeter/Cargo.toml" \
    "$repo_root/tools/wallpaper-adapter/Cargo.toml" \
    "$repo_root/tools/wallpaper-adapter/target/release/luma-wallpaper-dotfiles" \
    "$repo_root/systemd/user/example.service" \
    "$repo_root/tools/launcher/target/release/Luma" \
    "$repo_root/tools/launcher/target/release/luma-mail-eds" \
    "$repo_root/nwg-hello/hyprland.lua" \
    "$repo_root/hypr/hyprland-config/base.lua" \
    "$repo_root/hypr/monitor_layouts/default.lua" \
    "$repo_root/matugen/templates/greetd.css" \
    "$repo_root/greetd/config.toml"

  chmod +x "$repo_root/tools/launcher/target/release/Luma"
  chmod +x "$repo_root/tools/launcher/target/release/luma-mail-eds"

  local dir
  for dir in hypr kitty matugen niri nvim shell-greeter greetd bar tv-mode Luma; do
    mkdir -p "$repo_root/$dir"
  done
  touch "$repo_root/Luma/style.css"
}

verify_legacy_desktop_links_cleanup() {
  local temp_root fixture_root stub_root managed_home foreign_home dir

  temp_root="$(mktemp -d)"
  trap 'rm -rf -- "$temp_root"' RETURN
  fixture_root="$temp_root/repo"
  stub_root="$temp_root/stubs"
  managed_home="$temp_root/home-managed"
  foreign_home="$temp_root/home-foreign"

  make_setup_fixture "$fixture_root"
  make_stub_commands "$stub_root"
  mkdir -p "$managed_home/.config" "$foreign_home/.config"
  for dir in anyrun bspwm cairo-dock dunst eww polybar sxhkd waybar; do
    ln -s "$fixture_root/$dir" "$managed_home/.config/$dir"
  done
  ln -s /tmp/external-waybar "$foreign_home/.config/waybar"

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$managed_home" bash "$fixture_root/setup.sh" >/dev/null 2>&1
  for dir in anyrun bspwm cairo-dock dunst eww polybar sxhkd waybar; do
    [[ ! -L "$managed_home/.config/$dir" ]] \
      || { printf 'managed legacy link should be removed: %s\n' "$dir" >&2; exit 1; }
  done

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$foreign_home" bash "$fixture_root/setup.sh" >/dev/null 2>&1
  [[ -L "$foreign_home/.config/waybar" ]] \
    || { printf 'foreign desktop link should be preserved\n' >&2; exit 1; }
}

verify_luma_binary_link() {
  local temp_root
  local fixture_root
  local stub_root
  local test_home

  temp_root="$(mktemp -d)"
  trap 'rm -rf -- "$temp_root"' RETURN

  fixture_root="$temp_root/repo"
  stub_root="$temp_root/stubs"
  test_home="$temp_root/home"

  make_setup_fixture "$fixture_root"
  make_stub_commands "$stub_root"
  mkdir -p "$test_home/.config/Luma"
  printf 'personal preferences' > "$test_home/.config/Luma/config.json"
  printf 'generated palette' > "$test_home/.config/Luma/theme.css"

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$test_home" bash "$fixture_root/setup.sh" >/dev/null 2>&1

  [[ "$(readlink "$test_home/.config/Luma/style.css")" == "$fixture_root/Luma/style.css" ]] \
    || { printf 'setup should link persistent Luma styling\n' >&2; exit 1; }
  [[ "$(cat "$test_home/.config/Luma/config.json")" == 'personal preferences' ]] \
    || { printf 'setup should preserve personal Luma preferences\n' >&2; exit 1; }
  [[ "$(cat "$test_home/.config/Luma/theme.css")" == 'generated palette' ]] \
    || { printf 'setup should preserve the generated Luma theme\n' >&2; exit 1; }

  if [[ ! -L "$test_home/.local/bin/Luma" ]] \
    || [[ "$(readlink "$test_home/.local/bin/Luma")" != "$fixture_root/tools/launcher/target/release/Luma" ]]; then
    printf 'setup should expose the built Luma binary in ~/.local/bin\n' >&2
    exit 1
  fi

  [[ "$(readlink "$test_home/.local/bin/preview")" == "$fixture_root/scripts/preview.sh" ]] \
    || { printf 'setup should install the tracked FZF preview helper\n' >&2; exit 1; }
  [[ "$(readlink "$test_home/.local/bin/luma-mail-eds")" == "$fixture_root/tools/launcher/target/release/luma-mail-eds" ]] \
    || { printf 'setup should expose the Evolution mail helper\n' >&2; exit 1; }
}

make_stub_commands() {
  local stub_root="$1"

  mkdir -p "$stub_root"

  cat >"$stub_root/systemctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  cat >"$stub_root/sudo" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF

  chmod +x "$stub_root/systemctl" "$stub_root/sudo"

  # Most desktop contracts exercise installation with builds stubbed out.
  for build_command in cargo make; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$stub_root/$build_command"
    chmod +x "$stub_root/$build_command"
  done
}

verify_user_only_setup_skips_sudo() {
  local temp_root fixture_root stub_root test_home

  temp_root="$(mktemp -d)"
  trap 'rm -rf -- "$temp_root"' RETURN
  fixture_root="$temp_root/repo"
  stub_root="$temp_root/stubs"
  test_home="$temp_root/home"

  make_setup_fixture "$fixture_root"
  make_stub_commands "$stub_root"
  mkdir -p "$test_home"
  cat >"$stub_root/sudo" <<'EOF'
#!/usr/bin/env bash
touch "$SUDO_MARKER"
exit 1
EOF
  chmod +x "$stub_root/sudo"

  SUDO_MARKER="$temp_root/sudo-called" \
  INSTALL_SYSTEM_CONFIG=0 \
  PATH="$stub_root:/usr/bin:/bin" \
  HOME="$test_home" \
    bash "$fixture_root/setup.sh" >/dev/null 2>&1

  [[ ! -e "$temp_root/sudo-called" ]] \
    || { printf 'user-only setup should never invoke sudo\n' >&2; exit 1; }
}

verify_managed_stale_binary_link_cleanup() {
  local temp_root
  local fixture_root
  local stub_root
  local managed_home
  local foreign_home
  local stderr_log

  temp_root="$(mktemp -d)"
  trap 'rm -rf -- "$temp_root"' RETURN

  fixture_root="$temp_root/repo"
  stub_root="$temp_root/stubs"
  managed_home="$temp_root/home-managed"
  foreign_home="$temp_root/home-foreign"
  stderr_log="$temp_root/setup.stderr"

  make_setup_fixture "$fixture_root"
  make_stub_commands "$stub_root"

  mkdir -p "$managed_home/.local/bin" "$foreign_home/.local/bin"
  ln -s "$fixture_root/tools/bar/target/release/vigil" "$managed_home/.local/bin/vigil"
  ln -s "/tmp/external-vigil" "$foreign_home/.local/bin/vigil"

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$managed_home" bash "$fixture_root/setup.sh" >/dev/null 2>"$stderr_log"
  if [[ -L "$managed_home/.local/bin/vigil" ]]; then
    printf 'managed stale Vigil symlink should be removed when release binary is missing\n' >&2
    exit 1
  fi

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$foreign_home" bash "$fixture_root/setup.sh" >/dev/null 2>"$stderr_log"
  if [[ ! -L "$foreign_home/.local/bin/vigil" ]]; then
    printf 'foreign Vigil symlink should be preserved when release binary is missing\n' >&2
    exit 1
  fi
}

verify_legacy_cockpit_links_cleanup() {
  local temp_root
  local fixture_root
  local stub_root
  local test_home

  temp_root="$(mktemp -d)"
  trap 'rm -rf -- "$temp_root"' RETURN

  fixture_root="$temp_root/repo"
  stub_root="$temp_root/stubs"
  test_home="$temp_root/home"

  make_setup_fixture "$fixture_root"
  make_stub_commands "$stub_root"
  mkdir -p "$test_home/.config/systemd/user" "$test_home/.local/bin"
  ln -s "$fixture_root/bar" "$test_home/.config/cockpit-bar"
  ln -s \
    "$fixture_root/tools/bar/target/release/cockpit-bar" \
    "$test_home/.local/bin/cockpit-bar"
  ln -s \
    "$fixture_root/systemd/user/cockpit-bar.service" \
    "$test_home/.config/systemd/user/cockpit-bar.service"

  INSTALL_SYSTEM_CONFIG=0 PATH="$stub_root:/usr/bin:/bin" HOME="$test_home" bash "$fixture_root/setup.sh" >/dev/null 2>&1

  [[ ! -L "$test_home/.config/cockpit-bar" ]] \
    || { printf 'legacy managed config link should be removed\n' >&2; exit 1; }
  [[ ! -L "$test_home/.local/bin/cockpit-bar" ]] \
    || { printf 'legacy managed binary link should be removed\n' >&2; exit 1; }
  [[ ! -L "$test_home/.config/systemd/user/cockpit-bar.service" ]] \
    || { printf 'legacy managed service link should be removed\n' >&2; exit 1; }
}

require_fixed 'name = "vigil"' "tools/bar/Cargo.toml"
require_fixed '#[command(name = "vigil")]' "tools/bar/src/main.rs"
require_fixed '.application_id("me.robindecker.Vigil")' "tools/bar/src/ui/mod.rs"
require_fixed 'join("vigil.sock")' "tools/bar/src/ipc.rs"
require_fixed 'source "$HOME/.config/vigil/shell-integration.zsh"' "zshrc"
require_fixed "output_path = '~/.config/vigil/colors.css'" "matugen/config.toml"

require_fixed 'ExecStart=%h/.local/bin/vigil-auth' "systemd/user/vigil-auth.service"
require_fixed 'link_binary vigil-auth vigil-auth' "setup.sh"
require_path "bar/auth.css"
require_path "systemd/user/vigil.service"
require_fixed 'Description=Vigil Wayland desktop cockpit' "systemd/user/vigil.service"
require_fixed 'Type=simple' "systemd/user/vigil.service"
require_fixed 'Conflicts=dunst.service' "systemd/user/vigil.service"
require_fixed 'ExecStart=%h/.local/bin/vigil' "systemd/user/vigil.service"
require_fixed 'Restart=always' "systemd/user/vigil.service"
require_fixed 'RestartSec=2' "systemd/user/vigil.service"
require_fixed 'After=graphical-session.target' "systemd/user/vigil.service"
require_fixed 'PartOf=graphical-session.target' "systemd/user/vigil.service"
require_fixed 'WantedBy=graphical-session.target' "systemd/user/vigil.service"

require_path "systemd/user/awww-daemon.service"
require_path "systemd/user/awww-wallpaper.service"
require_fixed 'ExecStart=/usr/bin/awww-daemon -q' "systemd/user/awww-daemon.service"
require_fixed 'Requires=awww-daemon.service' "systemd/user/awww-wallpaper.service"
require_fixed 'After=graphical-session.target awww-daemon.service' "systemd/user/awww-wallpaper.service"
require_fixed 'ExecStart=%h/.dotfiles/scripts/awww_wallpaper_watcher.sh --watch' "systemd/user/awww-wallpaper.service"
reject_fixed 'awww-daemon -q' "scripts/awww_wallpaper_watcher.sh"
reject_fixed 'awww-daemon.sock' "scripts/awww_wallpaper_watcher.sh"

require_fixed 'hl.exec_cmd("~/.dotfiles/scripts/start_desktop_services.sh hyprland")' "hypr/hyprland-config/startup.lua"
reject_fixed 'systemctl --user restart' "hypr/hyprland-config/startup.lua"
require_fixed 'name = "vigil-blur", match = { namespace = "vigil" }, blur = false' "hypr/hyprland-config/base.lua"
require_fixed 'name = "vigil-ignore_alpha", match = { namespace = "vigil" }, ignore_alpha = 0.20' "hypr/hyprland-config/base.lua"

require_fixed 'spawn-sh-at-startup "~/.dotfiles/scripts/start_desktop_services.sh niri"' "niri/config.kdl"
reject_fixed 'systemctl --user restart' "niri/config.kdl"
require_path "scripts/start_desktop_services.sh"
bash "$ROOT/tests/desktop_startup_test.sh"
require_fixed 'match namespace="^vigil$"' "niri/config.kdl"
require_fixed 'Mod+B hotkey-overlay-title="Toggle Quick Settings" { spawn "vigil" "control-center" "toggle"; }' "niri/config.kdl"
require_fixed 'hl.bind("SUPER + B", hl.dsp.exec_cmd("vigil control-center toggle"), { description = "Toggle quick settings" })' "hypr/hyprland-config/bindings.lua"

require_fixed 'let root = gtk::CenterBox::new();' "tools/bar/src/ui/surface.rs"
reject_fixed 'CENTER_SLOT_MIN_WIDTH' "tools/bar/src/ui/surface.rs"
require_fixed 'context_row.set_accessible_role(gtk::AccessibleRole::Button);' "tools/bar/src/ui/surface.rs"
require_fixed 'context_stack.set_hhomogeneous(false);' "tools/bar/src/ui/surface.rs"
require_fixed 'context_label.set_xalign(0.5);' "tools/bar/src/ui/surface.rs"
require_fixed 'root.set_center_widget(Some(&center_slot));' "tools/bar/src/ui/surface.rs"
require_fixed 'system_box.append(&system_items);' "tools/bar/src/ui/surface.rs"
require_fixed 'status_button.update(&module.button);' "tools/bar/src/ui/surface.rs"
require_fixed 'center_for_click.show_page(focus);' "tools/bar/src/ui/surface.rs"
require_fixed 'window.set_default_size(512, -1);' "tools/bar/src/ui/control_center.rs"
require_fixed 'root.set_size_request(480, -1);' "tools/bar/src/ui/control_center.rs"
require_fixed 'window.set_namespace(Some("vigil-control-center"));' "tools/bar/src/ui/control_center.rs"
require_fixed 'window.set_layer(Layer::Overlay);' "tools/bar/src/ui/control_center.rs"
require_fixed 'window.set_exclusive_zone(-1);' "tools/bar/src/ui/control_center.rs"
require_fixed 'panel_scroll.set_child(Some(&page_morph));' "tools/bar/src/ui/control_center.rs"
require_fixed 'panel_morph.set_child(Some(&root));' "tools/bar/src/ui/control_center.rs"
require_fixed 'window.set_default_size(-1, BAR_HEIGHT);' "tools/bar/src/ui/surface.rs"
require_fixed 'stage::track_input(&window' "tools/bar/src/ui/control_center.rs"
require_fixed 'self.show_dismiss_windows(&window);' "tools/bar/src/ui/control_center.rs"
require_fixed 'motion.hide_dismiss_windows();' "tools/bar/src/ui/control_center.rs"
require_fixed 'window.set_keyboard_mode(KeyboardMode::Exclusive);' "tools/bar/src/ui/control_center.rs"
require_fixed 'viewport.set_destination(' "tools/bar/src/ui/control_center/dismiss_targets.rs"
require_fixed 'window.set_keyboard_mode(KeyboardMode::None);' "tools/bar/src/ui/control_center.rs"
require_fixed 'click.set_button(0);' "tools/bar/src/ui/control_center.rs"
require_fixed 'stack.set_hhomogeneous(true);' "tools/bar/src/ui/control_center.rs"
require_fixed 'page_morph.set_child(Some(&stack));' "tools/bar/src/ui/control_center.rs"
reject_fixed 'gtk::StackTransitionType::SlideLeft' "tools/bar/src/ui/control_center.rs"
require_fixed 'Self::Bluetooth => "bluetooth"' "tools/bar/src/ui/control_center.rs"
require_fixed 'nav_for_back.navigate(ControlCenterFocus::Overview, true);' "tools/bar/src/ui/control_center.rs"
require_fixed 'Open {} in Luma' "tools/bar/src/ui/control_center.rs"
require_fixed 'ControlRequest::ContextGet' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlRequest::ContextExecute' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlRequest::ControlCenterOpen' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlRequest::ControlCenterClose' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlCenterCommand::Open { context, output }' "tools/bar/src/main.rs"
require_fixed 'pub fn set_monitor(&self, monitor: &gtk::gdk::Monitor)' "tools/bar/src/ui/control_center.rs"
require_fixed 'ControlRequest::LockscreenGet' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlRequest::PresentationGet' "tools/bar/src/ui/mod.rs"
require_fixed 'ControlRequest::PresentationSet' "tools/bar/src/ui/mod.rs"
require_fixed 'lockscreen_snapshot(runtime.store.snapshot())' "tools/bar/src/ui/mod.rs"
require_fixed 'intent_for_context_action(runtime.store.snapshot(), action)' "tools/bar/src/ui/mod.rs"
require_fixed '"--context"' "tools/bar/src/actions.rs"
require_fixed '"--placement"' "tools/bar/src/actions.rs"
require_fixed '"bar-start"' "tools/bar/src/actions.rs"
require_fixed '.dotfiles/scripts/screenshot.sh' "tools/launcher/src/actions/desktop_controls.rs"
require_fixed '"vigil", &["osd", kind]' "tools/launcher/src/actions/desktop_controls.rs"
require_fixed 'ControlRequest::MediaGet' "tools/bar/src/ui/mod.rs"
require_fixed 'vigil media "$action_mode"' "scripts/now_playing.sh"
require_fixed '("timer:", SearchMode::Timers' "tools/launcher/src/model.rs"
require_fixed '("notif:", SearchMode::Notifications' "tools/launcher/src/model.rs"
require_fixed 'fn execute_vigil_command(' "tools/launcher/src/main.rs"
require_fixed 'fn desktop_mode_row(' "tools/bar/src/ui/control_center.rs"
require_fixed '"scripts/night_light.sh"' "tools/bar/src/actions.rs"
require_fixed '"scripts/night_light.sh"' "tools/launcher/src/actions/desktop_controls.rs"
require_fixed '"awww-wallpaper.service"' "tools/wallpaper-adapter/src/main.rs"
require_fixed '("wall:", SearchMode::Wallpapers' "tools/launcher/src/model.rs"
reject_fixed '.dotfiles/' "tools/launcher/src/sources/wallpapers.rs"
require_fixed 'output_with_input' "tools/launcher/src/sources/wallpapers.rs"
require_fixed 'merge_context_results' "tools/launcher/src/main.rs"
require_fixed 'Action::OpenCockpitContext' "tools/launcher/src/main.rs"
require_fixed '.launcher-context {' "matugen/templates/luma.css"
require_fixed 'fn reconcile_timers(' "tools/bar/src/ui/control_center/time.rs"
require_fixed 'fn build_time_page(' "tools/bar/src/ui/control_center/time.rs"
require_fixed 'gtk::Calendar::new()' "tools/bar/src/ui/control_center/time.rs"
require_fixed 'ActionIntent::OpenCalendar' "tools/bar/src/ui/control_center/time.rs"
require_fixed 'spawn_calendar_agenda_source' "tools/bar/src/ui/mod.rs"
require_fixed '"--agenda-json"' "tools/bar/src/sources/calendar.rs"
require_fixed '.time-calendar {' "bar/style.css"
require_fixed '.agenda-event {' "bar/style.css"
require_fixed '.timer-composer {' "bar/style.css"
require_fixed 'update_timer_row(widgets.get(&timer.id).expect("timer row"), timer);' "tools/bar/src/ui/control_center/time.rs"
require_fixed 'previous.add_css_class("media-transport-secondary");' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'play.add_css_class("media-transport-primary");' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'root.set_vexpand(false);' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'root.set_size_request(-1, 140);' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'artwork.set_content_fit(gtk::ContentFit::Cover);' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'root.set_measure_overlay(&artwork, false);' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'root.set_clip_overlay(&artwork, true);' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'self.artwork.show(' "tools/bar/src/ui/control_center.rs"
require_fixed '{{mpris:artUrl}}' "tools/bar/src/sources/media.rs"
require_fixed '&& same_track(previous, &event)' "tools/bar/src/sources/media.rs"
require_fixed 'const PREFERRED_PLAYER_FAMILIES: &[&str] = &[' "tools/bar/src/sources/media.rs"
require_fixed 'const BROWSER_PLAYER_FAMILIES: &[&str] = &[' "tools/bar/src/sources/media.rs"
require_fixed '.min_by_key(|state| player_selection_key(state))' "tools/bar/src/sources/media.rs"
require_fixed 'pub player: String,' "tools/bar/src/ui/control_center.rs"
require_fixed 'pub fn media_player(&self) -> Option<String> {' "tools/bar/src/ui/control_center.rs"
require_fixed 'ActionIntent::ControlMedia {' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'format!("--player={player}")' "tools/bar/src/actions.rs"
require_fixed 'Duration::from_millis(300)' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'if !track_changed && uri.is_none() {' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'prefer_artwork_candidate(' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'pub generation: u64,' "tools/bar/src/ui/artwork.rs"
require_fixed 'pub art_url: Option<String>,' "tools/bar/src/model.rs"
require_fixed 'const MAX_ARTWORK_BYTES: u64 = 8 * 1024 * 1024;' "tools/bar/src/ui/artwork.rs"
require_fixed 'const MAX_CACHE_FILES: usize = 64;' "tools/bar/src/ui/artwork.rs"
require_fixed '.media-card .media-transport-primary {' "bar/style.css"
require_fixed 'min-height: 140px;' "bar/style.css"
require_fixed '.control-slider-row scale:hover slider,' "bar/style.css"
require_fixed '.control-slider-icon {' "bar/style.css"
require_fixed '.control-slider-row button.volume-mute-button {' "bar/style.css"
require_fixed '.control-slider-row button.volume-mute-button.muted {' "bar/style.css"
require_fixed '.slider-value {' "bar/style.css"
require_fixed '.section-eyebrow {' "bar/style.css"
require_fixed '.summary-icon {' "bar/style.css"
require_fixed '.summary-value {' "bar/style.css"
require_fixed '.control-footer-arrow {' "bar/style.css"
require_fixed '.metric-segment.active {' "bar/style.css"
require_fixed '.metric-card.warning .metric-segment.active {' "bar/style.css"
require_fixed '.metric-card.critical .metric-segment.active {' "bar/style.css"
require_fixed 'const METRIC_SEGMENTS: usize = 10;' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn metric_visual(percent: Option<u8>) -> MetricVisual {' "tools/bar/src/ui/control_center.rs"
require_path "tools/bar/src/sources/storage.rs"
require_path "tools/bar/src/ui/control_center/storage.rs"
require_fixed 'ControlCenterFocus::Storage, &navigation' "tools/bar/src/ui/control_center.rs"
require_fixed '"--output=fstype,size,used,avail,pcent,target"' "tools/bar/src/sources/storage.rs"
require_fixed 'storage_seconds = 90' "tools/bar/config.example.toml"
require_fixed 'Self::Storage => "storage"' "tools/launcher/src/cockpit.rs"
require_fixed 'pub download_history: Vec<u64>,' "tools/bar/src/model.rs"
require_fixed 'const NETWORK_HISTORY_SAMPLES: usize = 60;' "tools/bar/src/sources/network.rs"
require_fixed 'fn read_network_counters(interface: &str)' "tools/bar/src/sources/network.rs"
reject_fixed 'recv_with_cancellation(&signal_events' "tools/bar/src/sources/network.rs"
require_fixed 'let network_page = network_page(wifi::WifiSection::new(action_sender.clone(), editor));' "tools/bar/src/ui/control_center.rs"
require_fixed 'self.network_page.wifi.set_visible(false);' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn draw_traffic_graph(' "tools/bar/src/ui/control_center/connectivity.rs"
require_fixed 'fn format_network_rate(rate: Option<u64>) -> String {' "tools/bar/src/ui/control_center/connectivity.rs"
require_fixed '.network-graph-card.download {' "bar/style.css"
require_fixed '.network-graph-card.upload {' "bar/style.css"
require_fixed 'pub wifi_available: bool,' "tools/bar/src/model.rs"
require_fixed 'pub ethernet_available: bool,' "tools/bar/src/model.rs"
require_fixed 'history: power.history.clone(),' "tools/bar/src/ui/control_center/power.rs"
require_fixed 'Graph::new(Metric::Level, "Battery level")' "tools/bar/src/ui/control_center/battery_history.rs"
require_fixed 'Graph::new(Metric::Draw, "Battery draw")' "tools/bar/src/ui/control_center/battery_history.rs"
require_fixed 'window.control-center-window .battery-plot {' "bar/style.css"
require_fixed 'pub battery_present: bool,' "tools/bar/src/model.rs"
require_fixed 'get_managed_objects()' "tools/bar/src/sources/network.rs"
# Passwords reach NetworkManager over D-Bus, never as process arguments.
reject_fixed 'nmcli' "tools/bar/src/sources/network.rs"
require_fixed 'formatter.write_str("<redacted>")' "tools/bar/src/model.rs"
require_fixed 'tile.toggle.set_visible(spec.toggle_available);' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn reflow_quick_grid' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn volume_slider_row()' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'fn volume_icon_name(muted: bool, percent: Option<u8>)' "tools/bar/src/ui/control_center/audio.rs"
require_fixed 'handle.send("toggle-mute", ActionIntent::ToggleMute);' "tools/bar/src/ui/control_center.rs"
require_fixed 'pub struct AudioOutputState {' "tools/bar/src/model.rs"
require_fixed 'SetAudioOutput {' "tools/bar/src/model.rs"
require_fixed 'fn parse_pactl_outputs(' "tools/bar/src/sources/audio.rs"
require_fixed 'ProcessSpec::new("pactl", ["set-default-sink", sink_name])' "tools/bar/src/actions.rs"
require_fixed '"move-sink-input".to_string(),' "tools/bar/src/actions.rs"
require_fixed 'audio_page.append(&section_eyebrow("Output"));' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn reconcile_audio_outputs(' "tools/bar/src/ui/control_center/audio.rs"
require_fixed '.audio-output-row.selected {' "bar/style.css"
reject_fixed 'Sound output' "tools/bar/src/ui/control_center.rs"
reject_fixed 'audio_switch' "tools/bar/src/ui/control_center.rs"
require_fixed 'pub struct BluetoothDeviceState {' "tools/bar/src/model.rs"
require_fixed 'pub enum BluetoothPairingPromptKind {' "tools/bar/src/model.rs"
require_fixed 'RegisterAgent' "tools/bar/src/sources/bluetooth.rs"
require_fixed '"KeyboardDisplay"' "tools/bar/src/sources/bluetooth.rs"
reject_fixed 'RequestDefaultAgent' "tools/bar/src/sources/bluetooth.rs"
require_fixed 'async fn request_confirmation(' "tools/bar/src/sources/bluetooth.rs"
require_fixed 'fn bluetooth_button(snapshot: &BarSnapshot, config: &AppConfig) -> SystemButtonSpec {' "tools/bar/src/ui/system.rs"
require_fixed 'button.system-module.bluetooth.needs-attention {' "bar/style.css"
require_fixed 'fn bluetooth_page() -> BluetoothPage {' "tools/bar/src/ui/control_center/connectivity.rs"
require_fixed 'fn bluetooth_pairing_prompt(' "tools/bar/src/ui/control_center/connectivity.rs"
require_fixed 'fn sync_bluetooth_discovery(' "tools/bar/src/ui/control_center/connectivity.rs"
require_fixed '.bluetooth-device-row.connected {' "bar/style.css"
reject_fixed 'connectivity_page("bluetooth-symbolic", "Bluetooth")' "tools/bar/src/ui/control_center.rs"
require_fixed 'pub struct KeyboardLayoutState {' "tools/bar/src/model.rs"
require_fixed 'SelectKeyboardLayout {' "tools/bar/src/model.rs"
require_fixed 'keyboard_page.append(&section_eyebrow("Available layouts"));' "tools/bar/src/ui/control_center.rs"
require_fixed 'fn reconcile_keyboard_layouts(' "tools/bar/src/ui/control_center.rs"
require_fixed '.keyboard-layout-row.selected {' "bar/style.css"
reject_fixed 'Switch keyboard layout' "tools/bar/src/ui/control_center.rs"
require_fixed 'stack.set_vhomogeneous(false);' "tools/bar/src/ui/control_center.rs"
require_fixed 'error_slot.set_visible(false);' "tools/bar/src/ui/control_center.rs"
require_fixed 'overview.append(&section_eyebrow("Device controls"));' "tools/bar/src/ui/control_center.rs"
require_fixed 'overview.append(&section_eyebrow("Levels"));' "tools/bar/src/ui/control_center.rs"
require_fixed 'overview.append(&section_eyebrow("System status"));' "tools/bar/src/ui/control_center.rs"
reject_fixed 'window.set_default_size(512, 680);' "tools/bar/src/ui/control_center.rs"
reject_fixed 'root.set_size_request(480, 648);' "tools/bar/src/ui/control_center.rs"
reject_fixed 'stack.set_size_request(-1, 488);' "tools/bar/src/ui/control_center.rs"
reject_fixed 'min-height: 648px;' "bar/style.css"
reject_fixed 'min-height: 488px;' "bar/style.css"
require_fixed '.set_visible(spec.battery_present);' "tools/bar/src/ui/control_center.rs"
require_fixed 'power_profile_icon(&snapshot.system.power.profile)' "tools/bar/src/ui/system.rs"
require_fixed 'window.control-center-window button:focus-visible,' "bar/style.css"
reject_fixed '@keyframes control-center-enter {' "bar/style.css"
reject_fixed '@keyframes control-center-exit {' "bar/style.css"
reject_fixed '.control-center-root.control-center-entering {' "bar/style.css"
reject_fixed '.control-center-root.control-center-exiting {' "bar/style.css"
require_fixed '@media (prefers-reduced-motion: reduce) {' "bar/style.css"
reject_fixed 'border: 2px solid @primary;' "bar/style.css"
require_fixed 'link_path "$DIR/Luma/style.css" "$HOME/.config/Luma/style.css"' "setup.sh"
require_fixed 'style_path.as_deref()' "tools/launcher/src/ui/theme.rs"
require_fixed 'focus_on_monitor(&center_for_click, button, focus)' "tools/bar/src/ui/surface.rs"
require_fixed 'focus_on_monitor(&view, button, ControlCenterFocus::Clock)' "tools/bar/src/ui/surface.rs"
require_fixed 'view.current_page() == focus' "tools/bar/src/ui/surface.rs"
require_fixed 'if !popover.is_visible() {' "tools/bar/src/ui/surface.rs"
require_fixed 'fn show_managed_window(' "tools/bar/src/ui/surface.rs"
require_fixed 'ManagedOverlay::ControlCenter(control_center.clone())' "tools/bar/src/ui/surface.rs"
require_fixed 'control_center.present_from(origin);' "tools/bar/src/ui/surface.rs"
require_fixed 'surface.control_center.dismiss_now();' "tools/bar/src/ui/surface.rs"
require_fixed 'view.dismiss();' "tools/bar/src/ui/surface.rs"
require_fixed 'pub fn dismiss(&self) {' "tools/bar/src/ui/control_center.rs"
require_fixed 'panel.slide(true);' "tools/bar/src/ui/control_center.rs"
require_fixed 'panel.slide(false);' "tools/bar/src/ui/control_center.rs"
reject_fixed 'panel.expand_from(' "tools/bar/src/ui/control_center.rs"
reject_fixed 'panel.collapse_into(' "tools/bar/src/ui/control_center.rs"
require_fixed 'ControlCenterMotionEvent::Present' "tools/bar/src/ui/control_center.rs"
require_fixed 'ControlCenterMotionEvent::Dismiss' "tools/bar/src/ui/control_center.rs"
reject_fixed 'surface.dismiss_popovers();' "tools/bar/src/ui/surface.rs"
require_fixed 'window.set_margin(Edge::Top, top_margin);' "tools/bar/src/ui/control_center.rs"
reject_fixed 'BAR_HEIGHT + SURFACE_MARGIN * 2,' "tools/bar/src/ui/surface.rs"
require_fixed 'name = "vigil-control-center-no_anim", match = { namespace = "vigil-control-center" }, no_anim = true' "hypr/hyprland-config/base.lua"
require_fixed 'name = "vigil-notifications-no_anim", match = { namespace = "vigil-notifications" }, no_anim = true' "hypr/hyprland-config/base.lua"

reject_fixed 'waybar' "hypr/hyprland-config/startup.lua"
reject_fixed 'waybar' "niri/config.kdl"
reject_fixed 'anyrun' "hypr/hyprland-config/startup.lua"

verify_managed_stale_binary_link_cleanup
verify_legacy_cockpit_links_cleanup
verify_legacy_desktop_links_cleanup
verify_luma_binary_link
verify_user_only_setup_skips_sudo

printf 'desktop contract ok\n'
