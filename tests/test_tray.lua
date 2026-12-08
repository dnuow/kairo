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
    local wakes = 0
    local env = setmetatable({
        X = {wake = function() wakes = wakes + 1 end},
        prefs = {language = language, close_to_tray = "no", minimize_to_tray = "no"},
        package = {config = "\\\n;\n?\n!\n-"},
        path = function(value) return (value:gsub("^~~/", "C:/KAIRO config/")) end,
        utils = {getpid = function() return 42 end, file_info = function() return {} end},
        io = {open = function() return {write = noop, close = noop, seek = noop, read = function() return "" end} end},
        os = {remove = noop},
        toast = noop,
        mp = {
            get_time = function() return 12 end,
            add_periodic_timer = function(interval)
                local timer = {interval = interval, kills = 0}
                timer.kill = function() timer.kills = timer.kills + 1 end
                timers[#timers + 1] = timer
                return timer
            end,
            observe_property = noop, add_forced_key_binding = noop, remove_key_binding = noop,
            command_native_async = function(spec, callback)
                commands[#commands + 1] = {spec = spec, callback = callback}
                return #commands
            end,
        },
    }, {__index = _G})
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
end

print("Tray localization checks passed: " .. checks)
