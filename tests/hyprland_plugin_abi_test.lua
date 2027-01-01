-- Run with: lua tests/hyprland_plugin_abi_test.lua
local root = arg[1] or "."
local real_open, real_popen, real_getenv, real_print = io.open, io.popen, os.getenv, print
local source_file = assert(real_open(root .. "/hypr/hyprland-config/plugins.lua"))
local source = source_file:read("*a")
source_file:close()
local local_dir = "/test/data/hyprland/plugins/"
local cache = "/var/cache/hyprpm/test/"
local current = "current_aq_0.16_hu_0.14_hg_0.6_hc_0.1_hlg_0.6"

local function run(files, version, login)
    local loaded, events = {}, {}
    local function file(contents)
        return {read = function() return contents end, close = function() end}
    end
    io.open = function(path)
        if path == "/proc/self/stat" then return file("123 (Hyprland)") end
        if files[path] then return file(files[path]) end
    end
    io.popen = function(command)
        assert(command == "/proc/123/exe --version 2>/dev/null")
        return version and file("Version ABI string: " .. version .. "\n") or nil
    end
    os.getenv = function(key)
        if login and key == "ODYSSEY_DEFER_PLUGINS" then return "1" end
        if login and key == "SHELL_TRANSITION_WALLPAPER" then return login.wallpaper end
        return ({HOME = "/test", USER = "test", XDG_DATA_HOME = "/test/data"})[key]
    end
    print = function() end
    hl = {
        plugin = {load = function(path) table.insert(loaded, path) end},
        config = function(values)
            assert(login and values.misc.disable_hyprland_logo == false and values.misc.force_default_wallpaper == 0)
            login.background = true
        end,
        get_loaded_plugins = function() return {} end,
        on = function(name, callback) events[name] = callback end,
        env = function(key, value)
            assert(key == "ODYSSEY_DEFER_PLUGINS" and value == "0")
            login.cleared = true
        end,
        timer = function(callback, opts)
            assert(opts.type == "oneshot" and opts.timeout == 2000)
            events.timeout = callback
        end,
        exec_cmd = function(command)
            assert(command == "/usr/bin/hyprctl reload" and login.cleared)
            login.reloads = login.reloads + 1
        end,
    }
    assert(load(source, "plugins.lua"))()
    if login then
        assert((login.background or false) == (#loaded == 1), "draw the background only with its image")
        events["hyprland.start"]()
        events["layer.opened"]({namespace = "vigil"})
        assert(login.reloads == 0, "wait for the curtain")
        if not login.timeout then
            events["layer.opened"]({namespace = "session-transition"})
            assert(login.reloads == 1, "load desktop plugins when the curtain maps")
            events["layer.opened"]({namespace = "session-transition"})
        end
        events.timeout()
        assert(login.reloads == 1, "reload exactly once even without a curtain")
    end
    return table.concat(loaded, "\n")
end

local files = {
    [local_dir .. "hymission.so"] = "binary",
    [local_dir .. "hypr-swipe-events.so"] = "binary",
    [cache .. "hymission/hymission.so"] = "binary",
    [cache .. "state.toml"] = "[state]\nhash = 'old'",
}
assert(run(files, current) == "", "unverified local and stale cached binaries must be skipped")
files[local_dir .. "hymission.so.abi"] = "old\n"
assert(run(files, current) == "", "stale local ABI must be skipped")
files[cache .. "state.toml"] = '[state]\nhash = "' .. current .. '"'
assert(run(files, current) == cache .. "hymission/hymission.so",
    "stale local build must fall back to compatible cache")
files[local_dir .. "hymission.so.abi"] = current .. "\n"
files[local_dir .. "hypr-swipe-events.so.abi"] = current .. "\n"
local background = local_dir .. "login-background.so"
local wallpaper = "/run/odyssey/background.png"
files[background] = "binary"
files[background .. ".abi"] = "old\n"
assert(run(files, current, {wallpaper = wallpaper, reloads = 0}) == "", "skip stale login plugin")
files[background .. ".abi"] = current .. "\n"
assert(run(files, current, {reloads = 0}) == "", "no wallpaper without published assets")
files["/var/cache/shell-greeter/current/theme.css"] = "colors"
assert(run(files, current, {reloads = 0}) == background, "continue the greeter's published wallpaper")
files["/var/cache/shell-greeter/current/theme.css"] = nil
assert(run(files, current, {wallpaper = wallpaper, reloads = 0}) == background)
assert(run(files, current, {wallpaper = wallpaper, timeout = true, reloads = 0}) == background)
assert(run(files, current) == local_dir .. "hymission.so\n" .. local_dir .. "hypr-swipe-events.so",
    "compatible local plugins must load and take precedence")
assert(run(files, nil) == "", "unknown running ABI must fail closed")
assert(run({}, current) == "", "clean installation must work without plugins")

-- Overview gestures: down shows the current workspace, up the whole monitor.
local function gestures(patched)
    local native, plugin, config = {}, {}, {}
    io.open = function() end
    io.popen = function() end
    os.getenv = function(key) return ({HOME = "/test", USER = "test"})[key] end
    print = function() end
    hl = {
        plugin = {
            load = function() end,
            hymission = {
                gesture = function(spec) table.insert(plugin, spec) end,
                open = function(scope) table.insert(config, {opened = scope or "default"}) end,
            },
        },
        get_loaded_plugins = function() return {{name = "hymission"}} end,
        -- Like Hyprland, report unknown keys as config errors even under pcall.
        config = function(values)
            local options = values.plugin.hymission
            if (options.forceall_only_active_monitor ~= nil or options.search_enabled ~= nil) and not patched then
                table.insert(config, {error = "unknown hymission option"})
                error("unknown hymission option")
            end
            for key, value in pairs(options) do config[key] = value end
        end,
        get_config = function(key)
            if key == "plugin.hymission.forceall_only_active_monitor" or key == "plugin.hymission.search_enabled" then
                return patched and 0 or nil
            end
        end,
        gesture = function(spec) table.insert(native, spec) end,
    }
    assert(load(source, "plugins.lua"))()
    return native, plugin, config
end

local native, plugin, config = gestures(true)
assert(#native == 0, "forked hymission must not register discrete overview swipes")
assert(config.gesture_invert_vertical == 0, "swiping down must open the current-workspace side")
assert(config.forceall_only_active_monitor == 1, "swiping down must stay on the cursor's monitor")
assert(config.only_active_monitor == 1, "default overview scope must stay on one monitor")
assert(config.search_enabled == 0, "the overview must not offer window search")
assert(config.workspace_strip_anchor == "top", "workspaces must line up along the top")
assert(config.hide_bar_when_strip == 0, "the overview strip must keep Vigil visible")
assert(#plugin == 2 and plugin[1].direction == "vertical" and plugin[1].action == "toggle"
    and plugin[1].recommand == true and plugin[1].fingers == 3,
    "vertical swipes must use the finger-tracked two-sided toggle")
assert(plugin[2].direction == "horizontal" and plugin[2].action == "workspace",
    "horizontal swipes must switch workspaces through hymission")

native, plugin, config = gestures(false)
assert(#plugin == 1 and plugin[1].direction == "horizontal",
    "upstream hymission must not use the all-monitor two-sided toggle")
assert(#native == 2, "upstream hymission must fall back to discrete swipes")
local by_direction = {}
for _, spec in ipairs(native) do by_direction[spec.direction] = spec end
by_direction.up.action()
by_direction.down.action()
assert(not config[1].error, "probing an upstream hymission must not raise a config error")
assert(config[1].opened == "default" and config[2].opened == "onlycurrentworkspace",
    "discrete swipes must open the current workspace (down) and the monitor (up)")

io.open, io.popen, os.getenv, print = real_open, real_popen, real_getenv, real_print
print("Hyprland plugin ABI and overview gesture checks passed.")
