local _, module_path = ...
local dir = (module_path or debug.getinfo(1, "S").source:sub(2)):match("(.*/)") .. "../"

return function(profile)
    local path = dir .. "monitors-" .. profile .. ".lua"
    local override = io.open(path, "r")
    if override then
        override:close()
    else
        local layout = profile == "laptop" and "laptop" or "default"
        path = dir .. "monitor_layouts/" .. layout .. ".lua"
    end
    require(path)

    -- Also cover direct --config launches of either profile.
    hl.env("HYPRLAND_PROFILE", profile)
end
