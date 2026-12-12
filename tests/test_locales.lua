-- Run from the repository root: lua tests/test_locales.lua
X = {}
prefs = {language = "English only"}
dofile("kairo-modules/system/locales/strings.lua")
dofile("kairo-modules/system/locales/pt.lua")

local checks = 0
local function equal(actual, expected, context)
    checks = checks + 1
    assert(actual == expected, (context or "translation") .. ": expected " ..
        tostring(expected) .. ", got " .. tostring(actual))
end

local capture = {
    ["English only"] = "With subtitles",
    ["Japanese only"] = "字幕あり",
    ["EN / JP"] = "With subtitles / 字幕あり",
    ["JP / EN"] = "字幕あり / With subtitles",
    ["Português"] = "Com legendas",
}
for mode, expected in pairs(capture) do
    prefs.language = mode
    equal(X.ui_text("With subtitles"), expected, mode .. " canonical caption")
    equal(X.ui_text("字幕あり / With subtitles"), expected, mode .. " legacy JP-first caption")
    equal(X.ui_text("With subtitles / 字幕あり"), expected, mode .. " legacy EN-first caption")
    equal(X.ui_text(X.ui_text("With subtitles")), expected, mode .. " repeated localization")
    equal(X.ui_text("João / Música"), "João / Música", mode .. " accented raw title")
    equal(X.ui_text("\1With subtitles"), "With subtitles", mode .. " literal bypass")
    equal(X.ui_text("Ctrl+Alt+B"), "Ctrl+Alt+B", mode .. " shortcut")
    equal(X.ui_text("F3 / Ctrl+H"), "F3 / Ctrl+H", mode .. " alternate shortcuts")
    equal(X.ui_text("0.6.9"), "0.6.9", mode .. " version")
end

prefs.language = "Japanese only"
equal(X.ui_text("3 tracks"), "3 曲", "Japanese track count")
equal(X.ui_text("Indexed 5 media files"), "5 件のメディアを登録済み", "Japanese index status")
equal(X.ui_text("Season 2"), "シーズン 2", "Japanese season order")
equal(X.ui_text("Filter: Video"), "絞り込み: 映像", "Japanese filter value")

prefs.language = "Português"
equal(X.ui_text("3 tracks"), "3 faixas", "Portuguese track count")
equal(X.ui_text("Indexed 5 media files"), "5 arquivos indexados", "Portuguese index status")
for _, message in ipairs({
    "Discovering media files", "Reading music tags", "Some music tags could not be read",
    "Music tag scan incomplete", "Files indexed; music tags could not be read",
    "Music tag scan could not be started", "Library index could not be saved",
    "Index could not be saved", "File scan failed", "Music tag scan failed",
    "Files indexed; index could not be saved", "Check the library roots and rescan.",
}) do
    assert(X.ui_text(message) ~= message, "Missing Portuguese scan status: " .. message)
    checks = checks + 1
end
equal(X.ui_text("Filter: Video"), "Filtro: Vídeo", "Portuguese filter value")
equal(X.ui_text("Playlist shuffled"), "Lista de reprodução embaralhada", "playlist status")
equal(X.ui_text("Audio delay (s)"), "Atraso do áudio (s)", "audio setting")
equal(X.ui_text("-5 to 5 (step 0.1)"), "-5 a 5 (passo 0.1)", "numeric help range")
equal(X.ui_text("Update to 0.6.9"), "Atualizar para 0.6.9", "update version suffix")
equal(X.ui_text("Restart to finish (0.6.9)"), "Reinicie para concluir (0.6.9)", "restart version suffix")

-- Dynamic messages preserve filenames/versions while translating the whole sentence.
equal(X.ui_text("Updated to v0.6.9 — restarting…"), "Atualizado para v0.6.9 — reiniciando…", "update completion suffix")
equal(X.ui_text("Missing shader: example.glsl / reinstall the full package"), "Shader ausente: example.glsl / reinstale o pacote completo", "missing shader guidance")
equal(X.ui_text("A-B loop: A set at 01:23"), "Repetição A-B: ponto A em 01:23", "A-B marker")
equal(X.ui_text("Clear all 3 playback history entries?"), "Apagar os 3 itens do histórico de reprodução?", "history confirmation count")
equal(X.ui_text("Default (alsa)"), "Padrão (alsa)", "stock audio backend description")
equal(X.ui_text("0 entries currently unavailable; disconnected drives can appear missing"), "0 itens indisponíveis; unidades desconectadas podem parecer ausentes", "unavailable file count")
equal(X.ui_text("TRACK ACTIONS"), "AÇÕES DA FAIXA", "playlist track actions")
equal(X.ui_text("Background"), "Fundo", "palette role")
equal(X.ui_text("BYPASS"), "DESATIVADO", "equalizer status")
equal(X.ui_text("Bypass"), "Desativar", "equalizer action")
equal(X.ui_text("UI DIAGNOSTIC"), "DIAGNÓSTICO DA INTERFACE", "diagnostic title")
equal(X.ui_text("Overlay updates"), "Atualizações da sobreposição", "diagnostic update count")
equal(X.ui_text("Render calls"), "Chamadas de renderização", "diagnostic render count")
equal(X.ui_text("Build + submit mean"), "Média de preparação e envio", "diagnostic average")
equal(X.ui_text("Build + submit P95"), "P95 de preparação e envio", "diagnostic percentile")
equal(X.ui_text("Active update interval P95"), "P95 do intervalo de atualização", "diagnostic interval percentile")
equal(X.ui_text("Active intervals sampled"), "Intervalos ativos medidos", "diagnostic sample count")
equal(X.ui_text("Media actions"), "Ações da mídia", "contextual media actions")
prefs.language = "Japanese only"
equal(X.ui_text("Missing shader: example.glsl / reinstall the full package"), "シェーダーがありません: example.glsl / 完全版パッケージを再インストールしてください", "Japanese missing shader guidance")
equal(X.ui_text("Default (alsa)"), "既定 (alsa)", "Japanese stock audio backend description")

-- Case-insensitive fallback must not depend on Lua hash iteration order.
prefs.language = "Japanese only"
local original = X.ui_text("queue url")
equal(original, "URL を追加", "explicit uppercase translation wins")
X.rebuild_translation_caps()
equal(X.ui_text("queue url"), original, "stable case lookup")

equal(X.search_text_key("REPRODUÇÃO"), "reproducao", "Portuguese case and accents")
equal(X.search_text_key("Áudio"), "audio", "capital accented initial")
equal(X.search_text_key("字幕"), "字幕", "Japanese search text")

function path(value) return (value:gsub("^~~/", "")) end
dofile("kairo-modules/system/settings/descriptions.lua")
equal(X.portuguese_help_text("Pause or resume media."), nil, "help stays lazy")
X.load_portuguese_help()
equal(X.portuguese_help_text("Pause or resume media."), "Pausar ou retomar a mídia.", "shortcut explanation")
X.unload_descriptions()
equal(X.portuguese_help_text("Pause or resume media."), nil, "help is released")

-- Load the actual setting definitions; mpv property writes are isolated stubs.
mp = {set_property = function() return true end}
gp = function(_, default) return default end
gn = function(_, default) return default end
X.font_options = function() return {} end
X.font_roles = {}
X.profile_defs = {}
theme_names = {}
stored = {}
release_ui_defaults = {}
release_option_defaults = {}
dofile("kairo-modules/system/settings/schema.lua")
dofile("kairo-modules/system/settings/interaction.lua")

-- Raw value titles (such as font families) still need a localized selection marker.
X.setting_detail = {k = "locale_test_choice", ui = true, values = {"yes", "no"}}
prefs.locale_test_choice = "yes"
for mode, selected in pairs({
    ["English only"] = "Selected",
    ["Japanese only"] = "選択中",
    ["EN / JP"] = "Selected / 選択中",
    ["JP / EN"] = "選択中 / Selected",
    ["Português"] = "SELECIONADO",
}) do
    prefs.language = mode
    equal(X.setting_value_rows()[1].sub, selected, mode .. " value selection marker")
end
X.setting_detail = nil
prefs.locale_test_choice = nil

category = 1
prefs.language = "Português"
local function finds_category(query, expected)
    X.settings_query = query
    for _, row in ipairs(X.setting_search_rows()) do
        if row.sub == expected then return true end
    end
    return false
end
equal(finds_category("legendas", "Subtitles"), true, "Portuguese subtitle search")
equal(finds_category("reprodução", "Playback"), true, "Portuguese playback search")
equal(finds_category("REPRODUCAO", "Playback"), true, "accentless uppercase search")
X.settings_query = "legendas"
prefs.language = "English only"
equal(#X.setting_search_rows(), 0, "search index changes with language")
prefs.language = "Português"
equal(finds_category("legendas", "Subtitles"), true, "Portuguese search after switching back")

-- Check the actual shared-playback headings and quality choices for fallback text.
do
    local room = setmetatable({X = {}, list_names = {}}, {__index = _G})
    local chunk
    if setfenv then
        chunk = assert(loadfile("kairo-modules/system/pages/jams.lua"))
        setfenv(chunk, room)
    else
        chunk = assert(loadfile("kairo-modules/system/pages/jams.lua", "t", room))
    end
    chunk()
    for view, caption in pairs(room.list_names) do
        if view:match("^watch%-") then
            assert(X.language_text(caption[1], caption[2]) ~= caption[2],
                "Missing Portuguese room heading: " .. view)
            checks = checks + 1
        end
    end
    assert(X.language_text("ルーム", "Room") ~= "Room", "Missing Portuguese playback room button")
    checks = checks + 1
    X.setting_detail = X.setting_specs.watch_quality
    local choices = X.setting_value_rows()
    for index, value in ipairs(X.setting_detail.values) do
        assert(choices[index].title ~= value, "Missing Portuguese Watch quality: " .. value)
        checks = checks + 1
    end
    X.setting_detail = nil
end

-- Japanese help is keyed by action ID, never by a shortcut's position in a list.
equal(X.japanese_key_help["@cycle pause"], "再生と一時停止を切り替えます。", "pause action help")
equal(X.japanese_key_help["settings"], "どの画面からでも設定を開きます。", "settings action help")
equal(X.japanese_key_help["@quit-watch-later"], "再生位置を保存してプレーヤーを終了します。", "quit action help")
for _, binding in ipairs(X.keybind_specs) do
    equal(type(X.japanese_key_help[binding[4]]), "string", "Japanese shortcut " .. binding[4])
    assert(X.pt_text(binding[5]) ~= binding[5], "Missing Portuguese shortcut help: " .. binding[4])
    checks = checks + 1
end

-- Every visible setting reference must have native Japanese and Portuguese text.
for _, cat in ipairs(cats) do
    for _, row in ipairs(cat.rows) do
        if not row.system_only and not row.keybind then
            equal(type(X.japanese_help[row.e]), "table", "Japanese reference " .. row.e)
            equal(type(X.descriptions[row.e]), "string", "setting purpose " .. row.e)
        end
        for _, field in ipairs({"descriptions", "setting_guidance"}) do
            local source = X[field][row.e]
            if source then
                assert(X.pt_text(source) ~= source, "Missing Portuguese " .. field .. ": " .. row.e)
                checks = checks + 1
            end
        end
    end
end

-- Status strings are presentation only. Never translate song titles or filenames.
for lang, expected in pairs({
    ['English only']='Checking saved blocks',
    ['Português']='Verificando blocos salvos',
    ['Japanese only']='保存済みのブロックを確認中',
    ['EN / JP']='Checking saved blocks / 保存済みのブロックを確認中',
    ['JP / EN']='保存済みのブロックを確認中 / Checking saved blocks',
}) do
    prefs.language=lang
    equal(X.ui_text('Checking saved blocks'),expected,lang)
    equal(X.ui_text('\1Paused'),'Paused','literal')
    if lang=='Português' or lang=='Japanese only' then
        for _,key in ipairs({'Transfer activity','Sender unreachable','Not enough space',
            'Error: IPC write failed','Could not play the shared link','Checking backup artwork',
            'Update verification failed','No server cover available','Playback source','RTT unavailable',
            'Cannot save file','Site denied access (403)','Sender ended sharing  ·  Rejoin and save to the same folder to resume'}) do
            assert(X.ui_text(key)~=key,lang..': '..key)
            checks=checks+1
        end
        for _,key in ipairs({'Now playing: ','Scrobbled: ','Bookmark saved / '}) do
            equal(X.ui_text(key..'Paused'):sub(-6),'Paused',lang..' literal title')
        end
    end
end
prefs.language='English only'

-- The sync reference describes the release-asset path used by the updater.
local updater_file = assert(io.open("kairo-modules/system/system/updater.lua", "rb"))
local updater_source = updater_file:read("*a")
updater_file:close()
assert(updater_source:find("/releases/latest/download/KAIRO-Patch.tar.gz", 1, true))
assert(X.descriptions["Sync from GitHub"]:find("latest published", 1, true))
assert(X.setting_guidance["Sync from GitHub"]:find("KAIRO-Patch.tar.gz", 1, true))
checks = checks + 3

print("Locale regression checks passed: " .. checks)
