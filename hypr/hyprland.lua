local profile = require("./hyprland-config/profile.lua")
require("./hyprland-config/" .. profile .. ".lua")

hl.bind("CTRL + SHIFT + 2", hl.dsp.global("com.t3tools.T3Code:capture-window"))
