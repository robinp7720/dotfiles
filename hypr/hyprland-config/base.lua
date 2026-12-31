-- Shared compositor settings for the desktop and greeter.
-- Keep the private backend out of child applications.
if os.getenv("ODYSSEY_FIRST_FRAME") == "1" then
    local path = os.getenv("LD_LIBRARY_PATH") or ""
    hl.env("LD_LIBRARY_PATH", (path:gsub("^/run/odyssey:?", "")))
end
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("QT_QPA_PLATFORM", "wayland")
hl.env("XCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", "capitaine-cursors")

-- The trial provides the shared image as wall0.png in greetd's private mount namespace.
local shared_boot = os.getenv("SHELL_TRANSITION_WALLPAPER") == "/run/odyssey/background.png"
hl.config({
    general = {
        gaps_in = 5,
        gaps_out = 5,
        border_size = 2,
        -- Neutral fallbacks until Matugen writes ../colors.lua.
        ["col.active_border"] = "rgb(c8c8c8)",
        ["col.inactive_border"] = "rgb(595959)",
        resize_on_border = true,
        extend_border_grab_area = 10,
        allow_tearing = true,
        layout = "dwindle",
    },
    misc = {
        allow_session_lock_restore = true,
        -- Match the greeter/desktop curtain across the compositor handoff.
        background_color = "rgb(000000)",
        disable_hyprland_logo = not shared_boot,
        force_default_wallpaper = shared_boot and 0 or -1,
        disable_splash_rendering = true,
    },
    animations = {
        enabled = true,
    },
    decoration = {
        rounding = 0,
        shadow = {
            enabled = false,
            range = 24,
            render_power = 3,
            color = "rgba(00000066)",
            offset = { 0, 8 },
            scale = 0.95,
        },
        dim_around = 0.45,
        inactive_opacity = 1,
        active_opacity = 1,
        blur = {
            ignore_opacity = false,
            new_optimizations = true,
            enabled = true,
            size = 7,
            xray = false,
            passes = 3,
            popups = true,
            special = true,
        },
    },
    dwindle = {
        preserve_split = true,
    },
    master = {
        allow_small_split = true,
    },
    debug = {
        vfr = true,
        disable_logs = false,
        enable_stdout_logs = true,
    },
})

-- Durations are deciseconds; see matugen/UI_STYLE.md for the shared motion scale.
hl.curve("settle", { type = "bezier", points = { { 0.16, 1 }, { 0.30, 1 } } })
hl.curve("leave", { type = "bezier", points = { { 0.55, 0 }, { 0.80, 0.30 } } })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 3.2, bezier = "settle", style = "slide" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 1.8, bezier = "leave", style = "slide" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 2.8, bezier = "settle" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 3.2, bezier = "settle", style = "slidefade 12%" })
hl.animation({ leaf = "specialWorkspace", enabled = true, speed = 3.2, bezier = "settle", style = "slidefadevert 10%" })
hl.animation({ leaf = "layersIn", enabled = true, speed = 3.2, bezier = "settle", style = "slide" })
hl.animation({ leaf = "layersOut", enabled = true, speed = 1.8, bezier = "leave", style = "slide" })
hl.animation({ leaf = "fade", enabled = true, speed = 1.8, bezier = "settle" })
hl.animation({ leaf = "fadeOut", enabled = true, speed = 1.4, bezier = "leave" })
hl.animation({ leaf = "border", enabled = true, speed = 1.8, bezier = "settle" })
hl.animation({ leaf = "borderangle", enabled = false })
hl.layer_rule({ name = "Luma-blur", match = { namespace = "Luma" }, blur = false })
hl.layer_rule({ name = "kitty-quick-access-blur", match = { namespace = "kitty-quick-access" }, blur = true })
hl.layer_rule({ name = "vigil-blur", match = { namespace = "vigil" }, blur = false })
-- Vigil owns the bar, quick-settings, and toast entrance animations.
hl.layer_rule({ name = "vigil-no_anim", match = { namespace = "vigil" }, no_anim = true })
hl.layer_rule({ name = "vigil-auth-no_anim", match = { namespace = "vigil-auth" }, no_anim = true, blur = false })
hl.layer_rule({ name = "vigil-control-center-no_anim", match = { namespace = "vigil-control-center" }, no_anim = true })
hl.layer_rule({ name = "vigil-notifications-no_anim", match = { namespace = "vigil-notifications" }, no_anim = true })
hl.layer_rule({ name = "tv-mode-no_anim", match = { namespace = "tv-mode" }, no_anim = true })
-- The TV handoff curtain animates its own opacity across all outputs.
hl.layer_rule({ name = "tv-mode-transition-no_anim", match = { namespace = "tv-mode-transition" }, no_anim = true, blur = false })
hl.layer_rule({ name = "session-transition-no_anim", match = { namespace = "session-transition" }, no_anim = true, blur = false })
hl.window_rule({ name = "tv-mode-no_anim", match = { class = "me[.]robindecker[.]TvMode" }, no_anim = true })
hl.layer_rule({ name = "vigil-control-center-blur", match = { namespace = "vigil-control-center" }, blur = false })
hl.layer_rule({ name = "vigil-notifications-blur", match = { namespace = "vigil-notifications" }, blur = false })
hl.layer_rule({ name = "kitty-quick-access-animation", match = { namespace = "kitty-quick-access" }, animation = "slide top" })
hl.layer_rule({ name = "Luma-animation", match = { namespace = "Luma" }, animation = "slide top" })
hl.layer_rule({ name = "Luma-ignore_alpha", match = { namespace = "Luma" }, ignore_alpha = 0.45 })
hl.layer_rule({ name = "vigil-ignore_alpha", match = { namespace = "vigil" }, ignore_alpha = 0.20 })
hl.layer_rule({ name = "vigil-control-center-ignore_alpha", match = { namespace = "vigil-control-center" }, ignore_alpha = 0.20 })
hl.layer_rule({ name = "vigil-notifications-ignore_alpha", match = { namespace = "vigil-notifications" }, ignore_alpha = 0.20 })
hl.layer_rule({ name = "vigil-osd-blur", match = { namespace = "vigil-osd" }, blur = false })
hl.layer_rule({ name = "vigil-osd-ignore_alpha", match = { namespace = "vigil-osd" }, ignore_alpha = 0.20 })
-- Unlike the morphing Vigil surfaces, the OSD leaves its entrance to Hyprland.
hl.layer_rule({ name = "vigil-osd-animation", match = { namespace = "vigil-osd" }, animation = "slide top" })

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
