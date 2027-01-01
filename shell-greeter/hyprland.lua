-- Dedicated pre-login compositor: no desktop startup, bindings, or plugins.
-- setup installs a monitor snapshot beside this file, for the first login.
require("./monitors.lua")
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

-- The desktop publishes later layouts as plain values. Matching its scale and
-- color format also avoids display mode changes when the session takes over.
-- This file belongs to the desktop user, so never run it as code.
local published = io.open("/var/cache/shell-greeter/current/monitors", "r")
if published then
    for line in published:lines() do
        local output, mode, position, scale, transform, bitdepth, cm, vrr =
            line:match("^([%w_.:-]+) ([%w_.@-]+) ([%w-]+) (%S+) ([%d-]) ([%d-]+) ([%w-]+) ([%d-])$")
        if output then
            hl.monitor({
                output = output,
                mode = mode ~= "-" and mode or "preferred",
                position = position ~= "-" and position or "auto",
                scale = tonumber(scale) or 1,
                transform = tonumber(transform),
                bitdepth = tonumber(bitdepth),
                cm = cm ~= "-" and cm or nil,
                vrr = tonumber(vrr),
            })
        end
    end
    published:close()
end

hl.env("XCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", "capitaine-cursors")
hl.config({
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, background_color = "rgb(000000)" },
    cursor = { no_hardware_cursors = 1 },
    animations = { enabled = false },
    decoration = { rounding = 0, shadow = { enabled = false }, blur = { enabled = false } },
})
hl.on("hyprland.start", function()
    hl.exec_cmd("/usr/local/libexec/shell-greeter-session")
end)
