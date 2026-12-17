-- Run from the repository root: lua tests/test_tray.lua
-- The subprocess API is mocked; this does not launch a Windows tray process.
local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, message)
end
local function noop() end
local expected = {
    ["English only"] = {"Restore KAIRO", "Play / pause", "Previous track", "Next track", "Exit KAIRO"},
    ["Japanese only"] = {"KAIROを表示", "再生／一時停止", "前の曲", "次の曲", "KAIROを終了"},
    ["Português"] = {"Restaurar KAIRO", "Reproduzir / pausar", "Faixa anterior", "Próxima faixa", "Sair do KAIRO"},
}
expected["EN / JP"], expected["JP / EN"] = {}, {}
for index = 1, 5 do
    expected["EN / JP"][index] = expected["English only"][index] .. " / " .. expected["Japanese only"][index]
    expected["JP / EN"][index] = expected["Japanese only"][index] .. " / " .. expected["English only"][index]
end

for language, labels in pairs(expected) do
    local commands, timers = {}, {}
    local wakes, trims = 0, 0
    local minimized, mailbox = nil, ""
    local env = setmetatable({
        X = {wake = function() wakes = wakes + 1 end, abort_thumbnail = noop,
            clear_images = noop, reset_osd_overlay = noop,
            trim_memory = function() trims = trims + 1 end},
        prefs = {language = language, close_to_tray = "no", minimize_to_tray = "no"},
        package = {config = "\\\n;\n?\n!\n-"},
        path = function(value) return (value:gsub("^~~/", "C:/KAIRO config/")) end,
        utils = {getpid = function() return 42 end, file_info = function() return {} end},
        io = {open = function() return {write = noop, close = noop, seek = noop,
            read = function() local data = mailbox; mailbox = ""; return data end} end},
        os = {remove = noop},
        toast = noop,
        mp = {
            get_time = function() return 12 end,
            add_periodic_timer = function(interval, callback)
                local timer = {interval = interval, kills = 0, callback = callback}
                timer.kill = function() timer.kills = timer.kills + 1 end
                timers[#timers + 1] = timer
                return timer
            end,
            observe_property = function(name, _, callback)
                if name == "window-minimized" then minimized = callback end
            end,
            add_forced_key_binding = noop, remove_key_binding = noop,
            command_native_async = function(spec, callback)
                commands[#commands + 1] = {spec = spec, callback = callback}
                return #commands
            end,
        },
    }, {__index = _G})
    env.X.cancel_drag = function() env.X.drag = nil end
    for _, module in ipairs({"locales/strings", "locales/pt", "system/tray"}) do
        local filename = "kairo-modules/system/" .. module .. ".lua"
        local chunk
        if setfenv then chunk = assert(loadfile(filename)); setfenv(chunk, env)
        else chunk = assert(loadfile(filename, "t", env)) end
        chunk()
    end
    check(env.X.tray_start(), language .. ": tray should start")
    local args = commands[1].spec.args
    check(#args == 9, language .. ": helper needs executable, PID, mailbox, icon, and five labels")
    check(args[1] == "C:/KAIRO config/kairo-modules/system/assets/kairo-tray.exe", language .. ": active helper path")
    check(args[2] == "42", language .. ": PID should remain a separate argument")
    check(args[3] == "C:/KAIRO config/kairo-tray-42-12000.cmds", language .. ": preserve mailbox argument")
    check(args[4] == "C:/KAIRO config/kairo.ico", language .. ": preserve custom icon argument")
    for index, label in ipairs(labels) do
        check(args[index + 4] == label, language .. ": wrong tray label/order at action " .. index)
    end
    check(env.X.tray_start() and #commands == 1, language .. ": repeated request must reuse the active tray")
    check(#timers == 1 and timers[1].interval == .25, language .. ": retain the single 250 ms mailbox timer")
    commands[1].callback(true, {status = 2})
    check(#commands == 2 and #commands[2].spec.args == 3, language .. ": failure should use legacy restore invocation")
    check(commands[2].spec.args[3] == "--restore", language .. ": restore command lost")
    check(timers[1].kills == 1 and env.X.tray_session == nil and env.X.tray_hidden == false and wakes == 1,
        language .. ": failed helper must release its session and wake the player")

    if language == "English only" then
        local function begin_drag()
            env.X.drag = {x = 12}
            env.X.pointer_sample = {x = 12, y = 10}
            env.hover_id = "seek"
        end
        local function check_released(path)
            check(not env.X.drag and not env.X.pointer_sample and not env.hover_id,
                path .. ": stale drag, pointer or hover must not survive suspension")
        end
        begin_drag()
        check(env.X.tray_start(), "Visible player can start a tray session")
        mailbox = "h"
        timers[#timers].callback()
        check_released("tray hide")
        check(env.X.tray_hidden and trims == 1, "Tray hide should suspend once")
        commands[#commands].callback(true, {status = 0})
        check(not env.X.tray_hidden and not env.X.tray_session, "Tray restore releases the session")
        check_released("tray restore")

        begin_drag()
        minimized("window-minimized", true)
        check_released("minimize")
        check(env.X.window_minimized and trims == 2, "Minimize should suspend once")
        check(env.X.tray_start(), "Minimized player can start a tray session")
        mailbox = "h"
        timers[#timers].callback()
        check(env.X.tray_hidden and trims == 2, "Tray hide must not suspend a minimized player twice")
        minimized("window-minimized", false)
        commands[#commands].callback(true, {status = 0})
        check(not env.X.window_minimized and not env.X.tray_hidden and not env.X.tray_session,
            "Minimized tray player restores without stale state")
    end
end

print("Tray localization and suspension checks passed: " .. checks)
