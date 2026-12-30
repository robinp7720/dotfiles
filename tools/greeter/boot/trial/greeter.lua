-- Minimal login session. The desktop still uses the user's normal Hyprland config.
require("./monitors.lua")
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1.2 })
hl.env("XCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", "capitaine-cursors")
hl.config({
    misc = {
        disable_hyprland_logo = false, force_default_wallpaper = 0,
        disable_splash_rendering = true, background_color = "rgb(372e47)",
    },
    ecosystem = { no_update_news = true, no_donation_nag = true },
    xwayland = { enabled = false },
    cursor = { no_hardware_cursors = 1 },
    animations = { enabled = false },
    decoration = { rounding = 0, shadow = { enabled = false }, blur = { enabled = false } },
})
hl.on("hyprland.start", function()
    hl.exec_cmd("/usr/local/libexec/shell-greeter-session")
end)
