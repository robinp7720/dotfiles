-- DRM reports the panel before Hyprland has configured any outputs. Check
-- connection status so an unused eDP connector does not select the laptop.
local profile = os.getenv("HYPRLAND_PROFILE")
if not profile or profile == "" then
    -- Hyprland reaps child processes, so read stdout instead of the exit code.
    local panels = io.popen("grep -hsx connected /sys/class/drm/card*-eDP-*/status")
    local connected = panels and panels:read("*l") == "connected"
    if panels then panels:close() end
    profile = connected and "laptop" or "desktop"
end
assert(profile == "desktop" or profile == "laptop", "Unknown HYPRLAND_PROFILE: " .. profile)
return profile
