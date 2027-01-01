# Shared desktop design and interaction

The core Wayland shell uses an industrial design: opaque surfaces, square geometry,
structural separators, and restrained morphing motion. This covers Vigil, Luma,
notifications, OSD, compositor window decoration, and the native shell greeter.
Lock screen, TV mode, and application interiors retain their existing styling.

- Spacing: 4, 8, 12, 16, 20, and 24 px.
- Geometry: 0 px corner radius for panels, rows, controls, and compositor frames.
  Circular application artwork may keep its intrinsic shape.
- Structure: one continuous 44 px bar at the top edge of every monitor. Quick
  settings attaches to the right edge directly below the bar; Luma stays centered.
  Notifications keep 10 px clearance below the bar.
- Borders: 1 px structural separators, with 2 px accent focus indicators.
  Separate settings sections with dividers rather than nested cards.
- Opacity: visible shell backplates are fully opaque. Internal tints use opaque
  color mixes. Transparent layer-shell stage windows remain necessary around
  morphing content; they do not receive pointer input outside visible shapes.
- Depth: flat fills, no gradients, glow, or ambient shadows.
- Typography: Cantarell for interface text, with Symbols Nerd Font limited to icon fallback;
  use 0xProto for clocks, workspace numbers, resource readings, and shortcut hints.
- Color: Matugen supplies wallpaper-derived neutral surfaces and primary accents.
  `primary` marks focus and selection, `tertiary` marks warnings, and `error`
  marks critical, failed, urgent, or destructive states. Inactive borders use
  `outline_variant`. Supporting text uses `on_surface_variant`.

Vigil's `cockpit_*` aliases and Luma's `luma_*` aliases use the same Material
roles. Edit templates before generated files. Application defaults retain their earlier rounded styling. This desktop selects
the opaque, square design through user configuration. Theme generation sends Vigil SIGHUP; Luma also watches
its generated theme so warm instances update after wallpaper changes.

Quick Settings slides down 12 px at full size in 160 ms and slides back up in
120 ms, with smooth easing and a brief fade. It never zooms or bounces, and
switching sections does not replay its entrance. Notifications still morph from
and back into their originating bar controls. Vigil uses its existing `calm`
critically damped springs: no elastic overshoot, squash-and-stretch, or oscillation.
Interrupted morphs reverse smoothly. Hover and focus colors take 160 ms; launcher
and window arrivals use short eased transitions without tilt or bounce. Infinite
motion is reserved for pending or urgent states. Avoid idle decorative animation.

Hyprland owns Luma's layer entry and exit. Vigil owns its bar, quick-settings,
and toast transitions, with compositor animation disabled for those namespaces.
GTK controls respect reduced motion; compositor animations can separately be
turned off with `animations = { enabled = false }`. Vigil retains `bold` as an
optional configuration mode; this desktop selects `experience.motion = "calm"`.

Every monitor retains a visible search button. Left-click opens Luma there;
right-click opens window search. Query preservation, Ctrl+1 through Ctrl+5,
Enter, Escape, launcher toggling, and monitor selection remain unchanged.
Quick settings closes on a repeated general toggle; requesting a specific page
switches there first if needed.

Renderer-specific limitations may require equivalent values rather than exact
syntax. Document any deliberate visual exception next to the affected rule.

## User styling

Vigil reads `~/.config/vigil/style.css` (tracked as `bar/style.css` here) and
Matugen's `colors.css`. Native layer margins, bar padding, panel/card/context
radii, and morph shadows come from `[style]` in `bar/config.toml`. Omitted values
restore Vigil's original floating, rounded geometry. Restart `vigil.service`
after changing native geometry; CSS and colors reload with SIGHUP.

Luma loads its original fallback and interaction CSS first, then Matugen's
`~/.config/Luma/theme.css`, then `~/.config/Luma/style.css`. Setup links only the
last file from `Luma/style.css`, preserving personal `config.json` preferences.
Both CSS files reload while Luma is running. Keep generated colors and panel
styling in `matugen/templates/luma.css`, and stable interaction overrides in
`Luma/style.css`. Removing both overrides restores Luma's original appearance.

The bar and launcher use a near-neutral surface with a small wallpaper tint in
both light and dark palettes. The rail follows the logical width of each output
when its size, scale, or orientation changes. One hairline marks its bottom edge.
Launcher, workspace strip, and system controls have 6 px vertical
clearance; workspace buttons have no vertical margins or horizontal padding so
the native moving marker matches the entire tab. Accent fills mark the active
workspace; the launcher and clock use quieter fills. No vertical cell dividers.
The center context uses supporting text, while critical states retain semantic
colors. CPU/memory and keyboard layout live in quick settings; AI usage, network,
Bluetooth, audio, power, notifications, and time remain on the primary rail.

Luma uses a 20 px panel inset, a compact search field, unframed icons, and a tinted
selected row with a fixed-width leading accent. The mode picker aligns names and
prefixes in two columns and marks the active mode with a check. Additional source
filters appear beneath the tabs when results span multiple filterable sources.

Quick settings shares the neutral rail backplate. The page title, local date,
and footer stay visible as the page scrolls between their dividers. Opening Luma
from the footer keeps the search on that display. Sentence-case headings group
the controls. Enabled tiles have a restrained accent fill,
unframed icons, and compact square switches. Level tracks in Vigil and Luma are
6 px with distinct 12 px handles and an interactive area at least 28 px tall.
Selected device rows use a
leading accent, and power profiles use an inset underline. Use window-scoped
selectors so GTK button defaults cannot override transparent navigation buttons.

## Authentication

Vigil Auth centers a 384 px opaque Spotlight panel on the focused output.
The backdrop dims only that output by 48% below the 44 px rail. This modal
surface intercepts pointer input over the dimmed area while the rail and its
shield stay visible. A matching lower inset keeps the panel centered on the
display. The surface appears immediately without a compositor slide or blur.

Use the Matugen roles in `bar/auth.css`, a 36 px shield, centered request and
account text, a 2 px focus indicator and equal-width actions. Details expands
below the controls. The panel scrolls when the available height is limited.

## Greeter

The Rust/GTK4 shell greeter is the desktop shell before login. Every output has
its session wallpaper and the 44 px rail. The clock sits where Vigil puts its
own. On the sign-in output (DP-3, or the first available one) the rail also
holds what belongs to the machine: the session picker at the left, the date in
the center, and suspend, restart and shut down beside the clock. Confirming a
restart or shutdown opens a panel below the rail at the right edge, in quick
settings' position. Cancel has the initial focus.

Sign-in uses the Vigil Auth panel: 384 px, opaque, centered between the rail and
a matching lower inset. The greeter compiles in `bar/auth.css`, so panel changes
apply to both after a rebuild. The wallpaper is not dimmed, because there is no
desktop behind the panel. `tools/greeter/src/style.css` repeats the rail metrics
from the end of `bar/style.css`; change them together.

Colors are Vigil's own generated `colors.css`, not a separate template.
Publication copies that file, each output's wallpaper and the monitor layout
atomically under `/var/cache/shell-greeter`. The pre-login process never needs
access to the user's home. Missing assets use the bundled neutral palette.

The greeter adds a small playful exception to the core shell's restrained
motion: the panel enters upward by 12 px over 280 ms; any key or pointer press
settles it. The rail does not move. Buttons press downward 1 px and spring back
over 180 ms. New authentication prompts reveal over 160 ms with 6 px travel;
rejected answers nudge only the response area by at most 4 px for 240 ms. These
effects preserve focus and input, run only on events, and never delay
authentication. An acknowledged launch shows a checkmark and lifts the panel 6 px
alongside the fade. GTK reduced motion or `SHELL_SESSION_REDUCED_MOTION=1` settles
all movements immediately, disables CSS transitions and the pending spinner's
rotation, and leaves status text visible. The wallpaper stays static.

After accepted login, the panel and rail contents fade out over 240 ms. The
wallpaper and the empty rail stay. Hyprland starts on the same wallpaper, covers
its startup with the same wallpaper and rail, and reveals the ready bar over
320 ms, with a four-second readiness timeout. Without published images both
sides use black. The curtain takes no input or keyboard focus. GTK reduced motion
(or `SHELL_SESSION_REDUCED_MOTION=1`) skips the curtain and its readiness wait.
