# Desktop Settings

`shell-settings` changes the bar, notifications, alerts, idle and lock timing,
night light, window spacing, motion and pointer from one window. Open **Desktop Settings** in Luma or use the gear in
Vigil's Quick Settings. Changes save as you make them. The arrow beside a changed
setting restores its default.

## Where changes go

The tracked configuration stays the default for every machine. Changes made here
are kept in untracked files that take precedence over it:

| Owner | File | Written by |
| --- | --- | --- |
| Vigil | `bar/config.local.toml` | `vigil config set` |
| Hyprland | `hypr/settings.lua`, loaded last by `hyprland.lua` | this app |
| Idle and lock | `hypr/hypridle.local.conf`, loaded after `hypridle.defaults.conf` | this app |
| Night light | `hypr/night_light.local` | `scripts/night_light.sh set` |
| Reduce motion | GNOME's `enable-animations`, plus `hypr/settings.lua` | this app |

Delete a file to restore that owner's defaults. Vigil validates a change before
saving it, and starts with `config.toml` alone if its overrides become invalid.
Hyprland changes are undone if the compositor reports an error in `settings.lua`.
Reloads leave the monitor layout alone.

An empty idle delay means never. The app refuses delays under a minute because
hypridle treats 0 as "immediately". Saving restarts `hypridle.service`, unless it
is stopped as in TV mode. The lock warning stays 30 seconds ahead of the lock.

Most changes apply at once. Notification settings need a Vigil restart, which the
banner offers. Hyprland rows are unavailable in a Niri session.

**Reduce motion** covers GTK apps, Vigil, Luma, browsers, Hyprland and TV mode.
Turning it off also restores the profile's window animations. Niri's own animations
and the lock screen's fade don't follow it.

The main monitor also shows the login form. Changing it publishes the name for the
greeter, which can't read `/home`; see `tools/greeter/README.md`.

## Adding a setting

Add a row to `src/pages.rs`. Vigil rows use the dotted path from `config.toml`. A
Hyprland row also needs its path in `PATHS` in `src/hyprland.rs`, and an idle row
its variable in `NAMES` in `src/idle.rs`. Bar items that Vigil places in the
configured order belong in `movable`.

## Tests

```sh
cargo test --locked --manifest-path tools/settings/Cargo.toml
```

`controls_save_reset_and_report_errors` is ignored by default because it opens a
window. It needs a Wayland session, `vigil` in `PATH`, and an `XDG_CONFIG_HOME`
under `/tmp` containing `vigil/config.toml` and `hypr/hypridle.defaults.conf`. Use a private `XDG_RUNTIME_DIR` with a
link to the Wayland socket so it can't reach the running Vigil, and
`GSETTINGS_BACKEND=keyfile` so **Reduce motion** stays private too. Set
`SETTINGS_TEST_SHOTS` to a directory to save a screenshot of each page.

`live_session_applies_and_resets` is also ignored. It changes the window gap in the
running Hyprland session for a moment. `live_service_survives_quick_changes` does
the same with the suspend delay and restarts the running idle service.
`live_session_reduces_motion_and_restores_it` turns animation off and on again.
