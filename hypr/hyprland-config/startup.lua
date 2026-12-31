local _, module_path = ...
local dir = (module_path or debug.getinfo(1, "S").source:sub(2)):match("(.*/)")

-- A login shell may not have added the tools installed by setup.sh.
local local_bin = assert(os.getenv("HOME")) .. "/.local/bin"
local path = os.getenv("PATH") or "/usr/local/bin:/usr/bin"
if not (":" .. path .. ":"):find(":" .. local_bin .. ":", 1, true) then
    hl.env("PATH", local_bin .. ":" .. path)
end

hl.env("BROWSER", "firefox")
hl.env("SSH_AUTH_SOCK", assert(os.getenv("XDG_RUNTIME_DIR"), "XDG_RUNTIME_DIR is required") .. "/gcr/ssh")

-- nwg-displays and the mode scripts write this watched Lua module.
local monitors = io.open(dir .. "../monitors.lua", "r")
if monitors then
    monitors:close()
    require(dir .. "../monitors.lua")
else
    hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
end

-- A config reload during a cast must preserve the negotiated output mode.
local cast = io.open(os.getenv("XDG_RUNTIME_DIR") .. "/vigil-cast/mode", "r")
if cast then
    local mode = cast:read("*l")
    cast:close()
    if mode and mode:match("^%d+x%d+@%d+$") then
        hl.monitor({ output = "CAST-1", mode = mode, position = "auto-right", scale = 1 })
    end
end

hl.on("hyprland.start", function()
    hl.exec_cmd("~/.dotfiles/scripts/start_desktop_services.sh hyprland")
    hl.exec_cmd("Luma --background")
    hl.exec_cmd("~/.dotfiles/scripts/album_art_watcher.sh &")
    hl.exec_cmd("setsid -f ~/.dotfiles/scripts/center_tws_login.sh")
    hl.exec_cmd("firefox")
    hl.exec_cmd("/usr/bin/kdeconnectd")
    hl.exec_cmd("/usr/bin/hyprsunset")
    hl.exec_cmd("~/.dotfiles/scripts/start_codex_self_improve_service.sh")
end)
