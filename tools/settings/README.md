# Desktop Settings

`shell-settings` changes the bar, notifications, alerts, window spacing, motion
and pointer from one window. Open **Desktop Settings** in Luma or use the gear in
Vigil's Quick Settings. Changes save as you make them. The arrow beside a changed
setting restores its default.

## Where changes go

The tracked configuration stays the default for every machine. Changes made here
are kept in two untracked files that take precedence over it:

| Owner | File | Written by |
| --- | --- | --- |
| Vigil | `bar/config.local.toml` | `vigil config set` |
| Hyprland | `hypr/settings.lua`, loaded last by `hyprland.lua` | this app |

Delete a file to restore that owner's defaults. Vigil validates a change before
saving it, and starts with `config.toml` alone if its overrides become invalid.
Hyprland changes are undone if the compositor reports an error in `settings.lua`.
Reloads leave the monitor layout alone.

Most changes apply at once. Notification settings need a Vigil restart, which the
banner offers. Hyprland rows are unavailable in a Niri session.

## Adding a setting

Add a row to `src/pages.rs`. Vigil rows use the dotted path from `config.toml`. A
Hyprland row also needs its path in `PATHS` in `src/hyprland.rs`.

## Tests

```sh
cargo test --locked --manifest-path tools/settings/Cargo.toml
```

`controls_save_reset_and_report_errors` is ignored by default because it opens a
window. It needs a Wayland session, `vigil` in `PATH`, and an `XDG_CONFIG_HOME`
under `/tmp` containing `vigil/config.toml`. Use a private `XDG_RUNTIME_DIR` with a
link to the Wayland socket so it can't reach the running Vigil. Set
`SETTINGS_TEST_SHOTS` to a directory to save a screenshot of each page.

`live_session_applies_and_resets` is also ignored. It changes the window gap in the
running Hyprland session for a moment.
