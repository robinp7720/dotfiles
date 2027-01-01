local profile = require("./hyprland-config/profile.lua")
require("./hyprland-config/" .. profile .. ".lua")

-- Values changed on this machine in Desktop Settings win over the profile.
local _, module_path = ...
local dir = (module_path or debug.getinfo(1, "S").source:sub(2)):match("(.*/)")
local settings = io.open(dir .. "settings.lua", "r")
if settings then
    settings:close()
    require("./settings.lua")
end

hl.bind("CTRL + SHIFT + 2", hl.dsp.global("com.t3tools.T3Code:capture-window"))
