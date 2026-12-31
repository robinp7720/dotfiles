#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_contains() {
  local file="$1"
  local expected="$2"

  if ! grep -Fq -- "$expected" "$ROOT_DIR/$file"; then
    printf 'Expected %s to contain:\n  %s\n' "$file" "$expected" >&2
    return 1
  fi
}

assert_count() {
  local file="$1"
  local expected_count="$2"
  local expected="$3"
  local actual_count

  actual_count="$(grep -Fc -- "$expected" "$ROOT_DIR/$file" || true)"
  if [[ "$actual_count" -ne "$expected_count" ]]; then
    printf 'Expected %s to contain %s occurrences of:\n  %s\nFound: %s\n' \
      "$file" "$expected_count" "$expected" "$actual_count" >&2
    return 1
  fi
}

assert_not_contains() {
  local file="$1"
  local rejected="$2"

  if grep -Fq -- "$rejected" "$ROOT_DIR/$file"; then
    printf 'Expected %s not to contain:\n  %s\n' "$file" "$rejected" >&2
    return 1
  fi
}

# Terminal opacity follows the shared Kitty config on every compositor.
assert_not_contains scripts/launch_kitty.sh 'background_opacity='

assert_contains matugen/templates/luma.css \
  'background-image: none;'
assert_contains matugen/templates/luma.css \
  'background-color: mix(@luma_surface, @luma_surface_highest, 0.66);'
assert_count matugen/templates/luma.css 2 \
  'background-color: transparent;'
assert_contains hypr/hyprlock.conf \
  'source = ~/.config/hypr/hyprlock-colors.conf'
assert_contains matugen/config.toml \
  "input_path = '~/.config/matugen/templates/hyprlock-colors.conf'"
assert_contains matugen/templates/hyprlock-colors.conf \
  '$lock_error = rgb({{colors.error.default.hex_stripped}})'

assert_contains matugen/templates/luma.css \
  'font-family: "Cantarell", sans-serif;'
assert_count hypr/hyprlock.conf 12 \
  'font_family = Cantarell'
assert_contains hypr/hyprlock.conf 'font_family = Cantarell Light'
assert_contains hypr/hyprlock.conf 'text = $TIME'
assert_contains hypr/hyprlock.conf 'outline_thickness = 0'
assert_contains hypr/hyprlock.conf 'inner_color = rgba(00000000)'
# The account, status, event, timer and track share a single text size.
assert_count hypr/hyprlock.conf 5 'font_size = 16'
assert_not_contains hypr/hyprlock.conf 'font_family = Cantarell ExtraBold'
assert_count hypr/hyprlock.conf 12 \
  'monitor = # @dashboard-monitor@'
assert_not_contains hypr/hyprlock.conf \
  'shape {'
assert_contains hypr/hyprlock.conf \
  'text = cmd[update:1000] ~/.dotfiles/scripts/lockscreen_context.sh timer'
assert_contains hypr/hyprlock.conf \
  'text = cmd[update:5000] ~/.dotfiles/scripts/lockscreen_context.sh indicators'
assert_contains hypr/hyprlock.conf \
  'onclick = ~/.dotfiles/scripts/now_playing.sh --toggle'
assert_contains tools/greeter/src/style.css \
  'font-family: "Cantarell", sans-serif;'
assert_contains matugen/UI_STYLE.md \
  'Typography: Cantarell for interface text, with Symbols Nerd Font limited to icon fallback'

assert_not_contains matugen/templates/luma.css 'JetBrains Mono'
assert_not_contains hypr/hyprlock.conf 'JetBrains Mono'
assert_not_contains tools/greeter/src/style.css 'JetBrains Mono'

assert_contains bar/style.css \
  '@define-color cockpit_shell #171b1e;'
assert_contains bar/style.css \
  '@define-color cockpit_panel #171b1e;'
assert_contains bar/style.css \
  '@define-color cockpit_text #eef5f8;'
assert_contains bar/style.css \
  '@define-color cockpit_muted #9eacb4;'
assert_contains bar/style.css \
  'background: transparent;'
assert_contains bar/style.css \
  '.bar-island {'
assert_contains bar/style.css \
  '.context-island {'
assert_not_contains bar/style.css \
  'min-width: 360px;'
assert_not_contains bar/style.css \
  '.context-chip.is-playing .context-icon,'
assert_contains bar/style.css 'animation: meaningful-pulse 680ms ease-in-out;'
assert_contains bar/style.css '.context-chip.is-complete .context-icon {'
assert_contains bar/style.css 'window.ambient-off .context-chip.is-complete .context-icon,'
assert_contains bar/style.css '.context-chip.is-running .context-icon {'
assert_not_contains bar/style.css \
  'button.system-module.charging image,'
assert_contains bar/style.css \
  'popover.control-center contents {'
assert_contains bar/style.css \
  '.quick-tile {'
assert_contains bar/style.css \
  'button.system-module {'
assert_not_contains bar/style.css '@surface'
assert_contains bar/style.css '.bar-root .auth-indicator {'
assert_contains bar/auth.css 'background: @cockpit_shell;'
assert_contains bar/auth.css 'background: rgba(5, 13, 16, 0.48);'
assert_contains hypr/hyprland-config/base.lua 'namespace = "vigil-auth" }, no_anim = true, blur = false'
assert_contains bar/auth.css 'box-shadow: inset 0 0 0 2px @primary;'
assert_contains tools/vigil-auth/src/ui.rs 'const BAR_HEIGHT: i32 = 44;'
assert_contains tools/vigil-auth/src/ui.rs 'window.set_margin(Edge::Top, BAR_HEIGHT);'
assert_contains tools/vigil-auth/src/ui.rs '.margin_bottom(BAR_HEIGHT)'

# Warm launcher and TV sessions follow wallpaper-driven theme changes.
assert_contains tools/launcher/src/ui/theme.rs 'monitor_file('
assert_contains matugen/templates/luma.css '.launcher-level scale highlight {'
assert_contains tools/tv-mode/src/ui.rs 'self.state["theme"] = theme();'

# Industrial core shell keeps actual backplates opaque and native geometry aligned.
assert_contains matugen/templates/bar-colors.css '@define-color cockpit_shell mix({{colors.surface.default.hex | grayscale}}, @surface, 0.24);'
assert_contains matugen/templates/luma.css '@define-color luma_surface mix({{colors.surface.default.hex | grayscale}}, {{colors.surface.default.hex}}, 0.24);'
assert_contains matugen/templates/bar-colors.css '@define-color cockpit_panel @surface_container_low;'
assert_not_contains bar/style.css 'linear-gradient('
assert_not_contains matugen/templates/luma.css 'linear-gradient('
assert_contains tools/launcher/src/ui/theme.rs 'linear-gradient('
assert_contains tools/launcher/src/ui/interaction.css 'rotate('
assert_not_contains tools/launcher/src/main.rs 'launcher-hints'
assert_contains Luma/style.css 'transform: none;'
assert_contains bar/config.toml 'motion = "calm"'
assert_contains tools/bar/src/config.rs 'surface_margin: 5,'
assert_contains tools/bar/src/config.rs 'panel_radius: 18,'
assert_contains bar/config.toml 'surface_margin = 0'
assert_contains bar/config.toml 'panel_radius = 0'
assert_contains bar/config.toml 'shadows = false'
assert_contains bar/style.css 'font-family: "0xProto", monospace;'
assert_contains matugen/templates/luma.css 'border-left: 2px solid transparent;'
assert_contains matugen/templates/luma.css 'border-left-color: @luma_primary;'
assert_contains Luma/style.css 'border-bottom-color: @luma_primary;'
assert_contains hypr/hyprland-config/base.lua 'rounding = 0'
assert_contains hypr/hyprland-config/base.lua 'local shared_boot = os.getenv("SHELL_TRANSITION_WALLPAPER") == "/run/odyssey/background.png"'
assert_contains hypr/hyprland-config/base.lua 'disable_hyprland_logo = not shared_boot'
assert_contains hypr/hyprland-config/base.lua 'force_default_wallpaper = shared_boot and 0 or -1'
assert_contains hypr/hyprland-config/base.lua 'disable_splash_rendering = true'
assert_contains matugen/templates/hyprland-colors.lua 'background_color = "rgb(000000)"'
assert_contains hypr/hyprland-config/base.lua 'namespace = "session-transition" }, no_anim = true, blur = false'
assert_contains niri/config.kdl 'geometry-corner-radius 0'

printf 'Desktop UI contracts verified.\n'
