-- GloryBound diagnostic (read-only). Version 1.3
-- Delta Executor / Android. No game actions, no HTTP, no loadstring.
-- Journal is in memory only; death/respawn preserves it, closing the UI does not.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local VERSION = "1.3"
local PLACE_ID = tostring(game.PlaceId)
local CAP = 3000
local RADIUS = 65
local MAX_TRACKED = 3
local TRACK_SCAN = 3.0
local TRACK_SCAN_MIN_GAP = 0.75
local TRACK_SCAN_EVENT_DELAY = 0.2
local TRACK_WATCH_LIMIT = 50
local TRACK_SAMPLE = 2.0
local MAX_PLAYER_ANIM_STOPS = 96
local MAX_TRACK_ANIM_STOPS = 48
local OBJECT_ID_CAP = 200
local STRING_ID_CAP = 128
local STRING_STORE_LIMIT = 256
local T0 = os.clock()
local WALL_START = "?"

do
    local ok, value = pcall(os.date, "!%Y-%m-%dT%H:%M:%SZ")
    if ok then WALL_START = tostring(value) end
end

local function clean(value, limit)
    local s = tostring(value == nil and "nil" or value)
    s = s:gsub("[%c]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if limit and #s > limit then s = s:sub(1, limit - 3) .. "..." end
    return s
end

local function n(value)
    if type(value) ~= "number" then return clean(value, 40) end
    if value ~= value then return "nan" end
    if value == math.huge then return "inf" end
    if value == -math.huge then return "-inf" end
    if value == math.floor(value) and math.abs(value) < 1e12 then return string.format("%d", value) end
    local s = string.format("%.3f", value):gsub("0+$", ""):gsub("%.$", "")
    return s
end

local function deltaText(value)
    if type(value) ~= "number" then return "?" end
    if value > 0 then return "+" .. n(value) end
    return n(value)
end

local function enumText(value)
    local text = tostring(value or "?")
    return string.match(text, "%.([%w_]+)$") or clean(text, 28)
end

local function clockText(ms)
    local total = math.max(0, math.floor(ms / 1000))
    local h = math.floor(total / 3600)
    local m = math.floor((total % 3600) / 60)
    local s = total % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%02d:%02d", m, s)
end

local function posText(part)
    if not part then return "?" end
    local ok, p = pcall(function() return part.Position end)
    if not ok or typeof(p) ~= "Vector3" then return "?" end
    return string.format("(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
end

local function rootOf(model, humanoid)
    local root = nil
    if humanoid then pcall(function() root = humanoid.RootPart end) end
    if not root and model then pcall(function() root = model.PrimaryPart end) end
    if not root and model then pcall(function() root = model:FindFirstChild("HumanoidRootPart") end) end
    return root
end

local S = {
    rec = false, closed = false, name = "", gen = 0,
    buf = {}, wi = 1, count = 0, total = 0, dropped = 0, firstDrop = nil,
    tags = {}, skips = {}, errors = {}, errSeen = {}, errCount = 0, lastErrLog = 0,
    segs = {}, starts = 0, clears = 0, deaths = 0, respawns = 0,
    lastDeath = nil, pending = false, lastHP = nil,
    everAnim = false, everHuman = false, everEnemy = false, everTool = false, attrOK = false,
    animatorMissing = false, enemyAnimatorMissing = false,
    rootFoundEver = false, rootSource = "?", rootChanges = 0, rootLastAt = nil, rootMissing = false,
    objectIds = setmetatable({}, { __mode = "k" }), objectIdCount = 0, objectIdOverflow = 0,
    stringIds = {}, stringIdCount = 0, stringIdOverflow = 0, stringIdLong = 0,
    unmapped = 0, inputOK = false,
    serializerOK = false, serializerPassed = 0, serializerTotal = 0,
    lifecycleOK = false, lifecyclePassed = 0, lifecycleTotal = 0,
    remoteEnabled = false, remoteApi = false, remoteApiWhy = "не проверено",
    remoteHookInstalled = false, remoteHookInChain = false, remoteEverInstalled = false,
    remoteRestoreVerified = false, remoteHookState = "off",
    remoteReleaseState = "", remoteReleaseReason = "",
    remoteCalls = 0, remoteCallsSession = 0, remoteFirstAt = nil, remoteFirstSessionAt = nil,
    remoteLastError = nil, remoteResidue = false, remoteOriginal = nil, remoteWrapper = nil,
    animEndsMissed = 0, enemyEndsMissed = 0, animPreexisting = 0, trackPreexisting = 0,
    enemyWatchers = 0, enemyFolders = 0, enemyScanCount = 0,
    trackedPlayers = 0, trackedNPCs = 0,
    enemyScanWantedAt = nil, animPreexistingCheck = nil,
    notify = nil, notifyAt = 0, notifyBad = false,
    inLogger = false,
}

local function safeObjectId(object, prefix)
    if not object then return (prefix or "OBJ") .. "?" end
    local existing = S.objectIds[object]
    if existing then return existing end
    S.objectIdCount = S.objectIdCount + 1
    if S.objectIdCount > OBJECT_ID_CAP then
        S.objectIdOverflow = S.objectIdOverflow + 1
        return (prefix or "OBJ") .. "OVER"
    end
    local id = (prefix or "OBJ") .. S.objectIdCount
    S.objectIds[object] = id
    return id
end

local function stringHash(value)
    local hash = 0
    for index = 1, #value do
        hash = (hash * 131 + string.byte(value, index)) % 1000000007
    end
    return string.format("%08x", math.floor(hash))
end

local function stringId(value)
    local existing = S.stringIds[value]
    if existing then return existing end
    if #value > STRING_STORE_LIMIT then
        S.stringIdLong = S.stringIdLong + 1
        return "H" .. stringHash(value)
    end
    if S.stringIdCount >= STRING_ID_CAP then
        S.stringIdOverflow = S.stringIdOverflow + 1
        return "H" .. stringHash(value)
    end
    S.stringIdCount = S.stringIdCount + 1
    local id = "S" .. S.stringIdCount
    S.stringIds[value] = id
    return id
end

local function resetStringIds()
    S.stringIds = {}
    S.stringIdCount = 0
    S.stringIdOverflow = 0
    S.stringIdLong = 0
end

local function redactText(value, limit)
    local text = clean(value, limit)
    text = text:gsub("Players%.[%w_]+", "Players.<player>")
    text = text:gsub('"[^"]*"', '"<redacted>"')
    text = text:gsub("'[^']*'", "'<redacted>'")
    text = text:gsub("%a:\\[^%s,;]+", "<path>")
    if S.name ~= "" then text = text:gsub(S.name, "<player>") end
    return text
end

local function say(tag, message)
    if S.closed then return end
    local ms = math.floor((os.clock() - T0) * 1000)
    local text = redactText(message, 700)
    local line = string.format("+%dms [%s] %s", ms, tag, text)
    if S.count < CAP then
        S.count = S.count + 1
        S.buf[S.wi] = line
        S.wi = (S.wi % CAP) + 1
    else
        if not S.firstDrop then S.firstDrop = ms end
        S.buf[S.wi] = line
        S.wi = (S.wi % CAP) + 1
        S.dropped = S.dropped + 1
    end
    S.total = S.total + 1
    S.tags[tag] = (S.tags[tag] or 0) + 1
end

local function recordError(source, err)
    if S.closed then return end
    S.errCount = S.errCount + 1
    local text = redactText(err, 180)
    text = clean(source, 28) .. ": " .. text
    if #S.errors < 8 and not S.errSeen[text] then
        S.errSeen[text] = true
        S.errors[#S.errors + 1] = text
    end
    local now = os.clock()
    if now - S.lastErrLog >= 1 then
        S.lastErrLog = now
        say("ERROR", text)
    end
end

local function guard(source, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then pcall(recordError, source, err) end
    end
end

local keyBuckets, globalBuckets = {}, {}

local function countSkip(group)
    S.skips[group] = (S.skips[group] or 0) + 1
end

local function allow(group, key, perKey, perGlobal)
    local now = os.clock()
    local glob = globalBuckets[group]
    if not glob then glob = { t = now, n = 0 }; globalBuckets[group] = glob end
    if now - glob.t >= 1 then glob.t = now; glob.n = 0 end
    if glob.n >= perGlobal then countSkip(group); return false end
    local bucket = keyBuckets[group]
    if not bucket then bucket = {}; keyBuckets[group] = bucket end
    local kb = bucket[key]
    if not kb then kb = { t = now, n = 0 }; bucket[key] = kb end
    if now - kb.t >= 1 then kb.t = now; kb.n = 0 end
    if kb.n >= perKey then countSkip(group); return false end
    glob.n = glob.n + 1
    kb.n = kb.n + 1
    return true
end

local function skipTotal()
    local total = 0
    for _, count in pairs(S.skips) do total = total + count end
    return total
end

local function createStopLimiter(maxActive, onMiss)
    local state = { active = 0, peak = 0, missed = 0 }
    local function trySubscribe()
        if state.active >= maxActive then
            state.missed = state.missed + 1
            if onMiss then pcall(onMiss, state) end
            return false
        end
        state.active = state.active + 1
        if state.active > state.peak then state.peak = state.active end
        return true
    end
    local function release()
        if state.active > 0 then state.active = state.active - 1 end
    end
    local function reset()
        state.active = 0
    end
    return state, trySubscribe, release, reset
end

local function addConn(list, connection)
    if connection then list[#list + 1] = connection end
    return connection
end

local function removeConn(list, connection)
    if not connection then return false end
    for index = #list, 1, -1 do
        if list[index] == connection then
            list[index] = list[#list]
            list[#list] = nil
            return true
        end
    end
    return false
end

local function queueEnemyScan(delay)
    if not S.rec or S.closed then return end
    local at = os.clock() + (delay or TRACK_SCAN_EVENT_DELAY)
    if not S.enemyScanWantedAt or at < S.enemyScanWantedAt then
        S.enemyScanWantedAt = at
    end
end

-- Remote/attribute strings are never emitted verbatim: only type and length.
-- Table keys are whitelisted; unknown keys are reduced to <key len=N>, and
-- sensitive keys redact the value. This is deliberately conservative.
local SENSITIVE_WORDS = {
    "password", "passwd", "secret", "token", "cookie", "auth", "session", "jwt",
    "apikey", "api_key", "accesskey", "privatekey", "chat", "message",
    "username", "displayname", "email", "userid", "user_id", "account",
}
local SAFE_TABLE_KEYS = {
    type = true, kind = true, action = true, id = true, index = true, slot = true,
    amount = true, value = true, count = true, damage = true, duration = true,
    cooldown = true, state = true, mode = true, phase = true, target = true,
    source = true, position = true, speed = true, status = true, skill = true,
    ability = true, weapon = true, item = true, tool = true, class = true,
    level = true, hp = true, health = true, enabled = true, flag = true,
    success = true, hit = true, blocked = true, character = true, humanoid = true,
}

local function sensitiveWord(value)
    local lower = string.lower(tostring(value or ""))
    for _, word in ipairs(SENSITIVE_WORDS) do
        if lower:find(word, 1, true) then return true end
    end
    return false
end

local function safeTypeName(value)
    local ok, name = pcall(function() return typeof(value) end)
    if ok and type(name) == "string" then return name end
    return type(value)
end

local function fmtKey(key)
    if type(key) == "number" then return n(key) end
    if type(key) ~= "string" then return "<" .. safeTypeName(key) .. ">" end
    local lower = string.lower(key)
    if sensitiveWord(lower) then return "<secret-key>" end
    if SAFE_TABLE_KEYS[lower] then return clean(lower, 20) end
    return string.format("<key len=%d>", #key)
end

local function fmtVal(v, depth)
    local t = type(v)
    if v == nil then return "nil" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then return n(v) end
    if t == "string" then
        return string.format("<string len=%d id=%s>", #v, stringId(v))
    end
    if t == "table" then
        if depth >= 2 then return "{...}" end
        local ok, result = pcall(function()
            local parts, count = {}, 0
            for key, item in pairs(v) do
                if count >= 6 then break end
                count = count + 1
                local keyText = fmtKey(key)
                local valueText
                if type(key) == "string" and sensitiveWord(key) then
                    valueText = "<redacted>"
                else
                    valueText = fmtVal(item, depth + 1)
                end
                parts[#parts + 1] = keyText .. "=" .. valueText
            end
            if count >= 6 then parts[#parts + 1] = "..." end
            return "{" .. table.concat(parts, ", ") .. "}"
        end)
        return ok and result or "{table}"
    end
    local ok, text = pcall(function()
        local valueType = typeof(v)
        if valueType == "Vector3" then
            return string.format("v3(%s,%s,%s)", n(v.X), n(v.Y), n(v.Z))
        elseif valueType == "CFrame" then
            local p = v.Position
            return string.format("cf(%s,%s,%s)", n(p.X), n(p.Y), n(p.Z))
        elseif valueType == "Instance" then
            if v.ClassName == "Player" then return "<Player>" end
            return "<Instance:" .. clean(v.ClassName, 32) .. ">"
        elseif valueType == "EnumItem" then
            return "<Enum:" .. clean(tostring(v), 40) .. ">"
        end
        return "<" .. clean(valueType, 32) .. ">"
    end)
    return ok and text or "<value>"
end

local function fmtArgs(...)
    local count = select("#", ...)
    if count == 0 then return " argc=0" end
    local shown = math.min(count, 6)
    local parts = {}
    for i = 1, shown do parts[i] = fmtVal(select(i, ...), 0) end
    if count > shown then parts[#parts + 1] = "+" .. (count - shown) end
    return clean(" argc=" .. count .. " args={" .. table.concat(parts, ", ") .. "}", 420)
end

local function runSerializerTests()
    local total, passed = 0, 0
    local failures = {}
    local function check(name, text, forbidden, required)
        total = total + 1
        for _, needle in ipairs(forbidden or {}) do
            if text:find(needle, 1, true) then
                failures[#failures + 1] = name .. ": leaked " .. needle
                return
            end
        end
        for _, needle in ipairs(required or {}) do
            if not text:find(needle, 1, true) then
                failures[#failures + 1] = name .. ": missing " .. needle
                return
            end
        end
        passed = passed + 1
    end

    check("short-secret-value", fmtVal({ note = "abc" }, 0), { "abc" }, { "<string len=3 " })
    check("token-key", fmtVal({ token = "abc" }, 0), { "abc" }, { "<secret-key>", "<redacted>" })
    check("chat-key", fmtVal({ chat = "hello" }, 0), { "hello" }, { "<secret-key>", "<redacted>" })
    check("nested-secret", fmtVal({ payload = { password = "xyz", action = "Attack", damage = 12 } }, 0),
        { "xyz", "Attack" }, { "damage=12", "<string len=6 ", "<redacted>" })
    check("player-name-key", fmtVal({ Bob = "secret" }, 0), { "Bob", "secret" }, { "<key len=3>" })
    check("normal-numbers", fmtVal({ damage = 12, enabled = true, count = 3 }, 0),
        {}, { "damage=12", "enabled=true", "count=3" })
    check("normal-args", fmtArgs(123, "Sword", true), { "Sword" },
        { "argc=3", "123", "true", "<string len=5 " })
    check("deep-table", fmtVal({ a = { b = { c = "deep" } } }, 0), { "deep" }, { "{...}" })
    check("at-string", fmtVal({ contact = "a@b.c" }, 0), { "a@b.c" }, { "<string len=5 " })
    check("long-string", fmtVal(string.rep("A", 200), 0), { "AAAA" }, { "<string len=200 " })

    local sameOne = fmtVal("repeat-value", 0)
    local sameTwo = fmtVal("repeat-value", 0)
    check("string-id-same", sameOne == sameTwo and "same" or "different", { "different" }, { "same" })
    local idOne = string.match(fmtVal("abc123", 0), "id=([%w]+)")
    local idTwo = string.match(fmtVal("xyz789", 0), "id=([%w]+)")
    check("string-id-distinct", (idOne and idTwo and idOne ~= idTwo) and "distinct" or "same",
        { "same" }, { "distinct" })
    check("sensitive-field-no-id", fmtVal({ token = "short" }, 0), { "id=" }, { "<redacted>" })

    S.stringIdCount = STRING_ID_CAP
    S.stringIdOverflow = 0
    local overflowText = fmtVal("unique-overflow-value", 0)
    check("string-id-overflow", overflowText, { "id=S" }, { "id=H" })
    check("string-id-overflow-count", S.stringIdOverflow > 0 and "yes" or "no", { "no" }, { "yes" })
    resetStringIds()

    S.serializerPassed = passed
    S.serializerTotal = total
    S.serializerOK = (passed == total)
    if #failures == 0 then
        say("SELFTEST", string.format("serializer %d/%d PASS", passed, total))
    else
        say("SELFTEST", string.format("serializer %d/%d FAIL", passed, total))
        for _, failure in ipairs(failures) do
            pcall(recordError, "selftest", failure)
        end
    end
end

runSerializerTests()

-- Singleton and environment
local genv = _G
if type(getgenv) == "function" then
    local ok, value = pcall(getgenv)
    if ok and type(value) == "table" then genv = value end
end
do
    local old = genv.__GloryBoundDiagnostic
    if type(old) == "table" and old.__gbdiag == true and type(old.Close) == "function" then
        pcall(old.Close)
    end
end
if genv.__GloryBoundRemoteHookResidue then
    S.remoteResidue = true
    S.remoteHookInChain = true
    S.remoteHookInstalled = true
    S.remoteHookState = "blocked: остаток предыдущего hook; перезапустите экзекьютор"
end

local player = Players.LocalPlayer
if not player then
    for _ = 1, 50 do task.wait(0.2); player = Players.LocalPlayer; if player then break end end
end
if not player then error("[GB Diag] LocalPlayer не найден.") end
S.name = player.Name

local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 8)
if not playerGui then error("[GB Diag] PlayerGui не найден.") end

local caps = {
    hitTest = false, gethui = false, touch = UIS.TouchEnabled, keyboard = UIS.KeyboardEnabled,
    clipboard = type(setclipboard) == "function" or type(toclipboard) == "function",
    clipboardOK = nil, clipboardErr = nil,
    write = type(writefile) == "function", writeOK = nil, writeErr = nil,
    remoteApi = false, remoteWhy = "не проверено", inputMode = "нет",
    executor = "не определён",
}
do
    local name, version
    if type(identifyexecutor) == "function" then
        local ok, a, b = pcall(identifyexecutor)
        if ok then name, version = a, b end
    end
    if not name and type(getexecutorname) == "function" then
        local ok, a, b = pcall(getexecutorname)
        if ok then name, version = a, b end
    end
    caps.executor = name and (clean(name, 40) .. (version and (" " .. clean(version, 20)) or "")) or "не определён (Delta?)"
end

local container = playerGui
if type(gethui) == "function" then
    local ok, hidden = pcall(gethui)
    if ok and typeof(hidden) == "Instance" then container = hidden; caps.gethui = true end
end

do
    local ok, objects = pcall(function() return playerGui:GetGuiObjectsAtPosition(0, 0) end)
    if ok and (type(objects) == "table" or objects == nil) then
        caps.hitTest = true
        caps.inputMode = "GetGuiObjectsAtPosition"
    else
        caps.inputMode = "недоступен (нет hit-test)"
    end
end

local setClip = type(setclipboard) == "function" and setclipboard or (type(toclipboard) == "function" and toclipboard or nil)

local function sensitiveName(object)
    local name = ""
    pcall(function() name = object.Name end)
    return sensitiveWord(name)
end

local function remoteLogger(remote, method, ...)
    if sensitiveName(remote) then countSkip("remote-sensitive"); return end
    local remoteId = safeObjectId(remote, "R")
    if not allow("remote", remoteId, 6, 35) then return end
    local cls = "?"
    pcall(function() cls = remote.ClassName end)
    local abbr = ({ RemoteEvent = "RE", RemoteFunction = "RF", UnreliableRemoteEvent = "URE", BindableEvent = "BE" })[cls] or cls
    S.remoteCalls = S.remoteCalls + 1
    S.remoteCallsSession = S.remoteCallsSession + 1
    if not S.remoteFirstAt then
        S.remoteFirstAt = os.clock()
    end
    if not S.remoteFirstSessionAt then
        S.remoteFirstSessionAt = os.clock()
        S.remoteHookState = "installed; первый вызов записан"
        say("SYS", "remote: первый записанный вызов; hook подтверждён наблюдением")
    end
    say("REMOTE", string.format("%s %s [%s]%s", method, remoteId, clean(abbr, 12), fmtArgs(...)))
end

local function readNamecallCurrent()
    if type(getrawmetatable) ~= "function" then return nil, "getrawmetatable отсутствует" end
    local ok, mt = pcall(getrawmetatable, game)
    if not ok or type(mt) ~= "table" then return nil, "getrawmetatable(game) недоступен" end
    local okRead, current = pcall(function() return rawget(mt, "__namecall") end)
    if not okRead or type(current) ~= "function" then return nil, "__namecall не найден" end
    return current
end

local function refreshRemoteApi()
    if type(hookmetamethod) ~= "function" then
        caps.remoteApi = false
        caps.remoteWhy = "hookmetamethod отсутствует"
        S.remoteApi, S.remoteApiWhy = false, caps.remoteWhy
        return false
    end
    if type(getnamecallmethod) ~= "function" then
        caps.remoteApi = false
        caps.remoteWhy = "getnamecallmethod отсутствует"
        S.remoteApi, S.remoteApiWhy = false, caps.remoteWhy
        return false
    end
    if type(getrawmetatable) ~= "function" then
        caps.remoteApi = false
        caps.remoteWhy = "getrawmetatable отсутствует (безопасное восстановление невозможно)"
        S.remoteApi, S.remoteApiWhy = false, caps.remoteWhy
        return false
    end
    local current, why = readNamecallCurrent()
    if not current then
        caps.remoteApi = false
        caps.remoteWhy = why
        S.remoteApi, S.remoteApiWhy = false, caps.remoteWhy
        return false
    end
    caps.remoteApi = true
    caps.remoteWhy = "API обнаружен; hook ещё не устанавливался"
    S.remoteApi, S.remoteApiWhy = true, caps.remoteWhy
    return true
end

local function remoteInstallDecision(state)
    if state.remoteHookInChain then return "reuse" end
    if state.remoteEverInstalled and not state.remoteRestoreVerified then return "blocked" end
    return "install"
end

local function remoteRestoreDecision(current, wrapper, original)
    if type(current) ~= "function" then return "unknown" end
    if current ~= wrapper then return "foreign" end
    if type(original) ~= "function" then return "no_original" end
    return "safe"
end

local function releaseRemoteHook(reason)
    S.remoteReleaseReason = reason or ""
    if not S.remoteHookInstalled and not S.remoteHookInChain then
        S.remoteReleaseState = "не установлен"
        S.remoteHookState = S.remoteEnabled and "armed" or "off"
        return true
    end
    local current, why = readNamecallCurrent()
    if not current then
        S.remoteReleaseState = "не освобождён: " .. tostring(why)
        S.remoteHookState = "passive/unverified"
        S.remoteHookInChain = true
        S.remoteHookInstalled = true
        genv.__GloryBoundRemoteHookResidue = true
        return false
    end
    local decision = remoteRestoreDecision(current, S.remoteWrapper, S.remoteOriginal)
    if decision == "safe" then
        local ok, err = pcall(hookmetamethod, game, "__namecall", S.remoteOriginal)
        if not ok then
            S.remoteReleaseState = "restore error: " .. redactText(err, 100)
            S.remoteHookState = "passive/unverified"
            S.remoteHookInChain = true
            S.remoteHookInstalled = true
            S.remoteRestoreVerified = false
            genv.__GloryBoundRemoteHookResidue = true
            return false, S.remoteReleaseState
        end
        local after = readNamecallCurrent()
        if after == S.remoteOriginal then
            S.remoteHookInChain = false
            S.remoteHookInstalled = false
            S.remoteRestoreVerified = true
            S.remoteReleaseState = "восстановлен; проверка метатаблицы совпала"
            S.remoteHookState = S.remoteEnabled and "armed" or "off"
            caps.remoteWhy = "API доступен; hook снят"
            genv.__GloryBoundRemoteHookResidue = nil
            return true
        end
        S.remoteHookInChain = true
        S.remoteHookInstalled = true
        S.remoteRestoreVerified = false
        S.remoteReleaseState = "восстановление не подтверждено; hook оставлен пассивным"
        S.remoteHookState = "passive/unverified"
        genv.__GloryBoundRemoteHookResidue = true
        return false, S.remoteReleaseState
    elseif decision == "foreign" then
        S.remoteHookInChain = true
        S.remoteHookInstalled = true
        S.remoteRestoreVerified = false
        S.remoteReleaseState = "не освобождён: поверх установлен чужой hook или цепочка изменена"
        S.remoteHookState = "passive/foreign"
        genv.__GloryBoundRemoteHookResidue = true
        return false, S.remoteReleaseState
    else
        S.remoteHookInChain = true
        S.remoteHookInstalled = true
        S.remoteRestoreVerified = false
        S.remoteReleaseState = "не освобождён: нельзя безопасно определить original (" .. decision .. ")"
        S.remoteHookState = "passive/unverified"
        genv.__GloryBoundRemoteHookResidue = true
        return false, S.remoteReleaseState
    end
end

local function installRemoteHook()
    if not S.remoteEnabled then
        S.remoteHookState = "off"
        return false, "remote выключен пользователем"
    end
    if S.remoteResidue then
        S.remoteHookState = "blocked: остаток предыдущего hook; перезапустите экзекьютор"
        return false, S.remoteHookState
    end
    if not S.remoteApi and not refreshRemoteApi() then
        S.remoteHookState = "API недоступен"
        return false, caps.remoteWhy
    end
    local decision = remoteInstallDecision(S)
    if decision == "reuse" then
        S.remoteHookInstalled = true
        S.remoteHookState = "reused; chain safety unverified"
        caps.remoteWhy = "API доступен; hook переиспользован"
        genv.__GloryBoundRemoteHookResidue = true
        return true
    elseif decision == "blocked" then
        S.remoteHookState = "blocked: состояние прошлого hook неизвестно; перезапустите скрипт"
        S.remoteLastError = "Накопление hook предотвращено; нужен перезапуск скрипта."
        return false, S.remoteLastError
    end

    local before, why = readNamecallCurrent()
    if not before then
        S.remoteHookState = "API недоступен"
        S.remoteLastError = why
        return false, why
    end

    -- Original from rawget is used only as an emergency fallback while the
    -- hook installs. After hookmetamethod returns, the authoritative chain
    -- function is the returned value.
    S.remoteOriginal = before
    local wrapper = function(self, ...)
        if S.remoteEnabled and S.rec and not S.inLogger then
            local okMethod, method = pcall(getnamecallmethod)
            if okMethod and (method == "FireServer" or method == "InvokeServer" or method == "Fire") then
                local cls = nil
                pcall(function() cls = self.ClassName end)
                if cls == "RemoteEvent" or cls == "RemoteFunction"
                    or cls == "UnreliableRemoteEvent" or cls == "BindableEvent" then
                    local argc = select("#", ...)
                    local args = { ... }
                    local okHook, hookErr = pcall(function()
                        S.inLogger = true
                        local okLog, logErr = pcall(function()
                            remoteLogger(self, method, table.unpack(args, 1, argc))
                        end)
                        S.inLogger = false
                        if not okLog then pcall(recordError, "remote", logErr) end
                    end)
                    if not okHook then
                        S.inLogger = false
                        pcall(recordError, "namecall", hookErr)
                    end
                end
            elseif not okMethod then
                pcall(recordError, "namecall-method", method)
            end
        end
        local callOriginal = S.remoteOriginal
        if type(callOriginal) ~= "function" then
            error("GloryBound remote hook: original function unavailable", 0)
        end
        return callOriginal(self, ...)
    end
    S.remoteWrapper = wrapper
    -- Marker before installation closes the crash window between chain
    -- replacement and the success bookkeeping below.
    genv.__GloryBoundRemoteHookResidue = true

    local ok, returned = pcall(hookmetamethod, game, "__namecall", wrapper)
    if not ok then
        S.remoteEnabled = false
        local current = readNamecallCurrent()
        if current == wrapper then
            S.remoteHookInstalled, S.remoteHookInChain, S.remoteEverInstalled = true, true, true
            releaseRemoteHook("install error")
        elseif current == before then
            S.remoteHookInstalled, S.remoteHookInChain = false, false
            genv.__GloryBoundRemoteHookResidue = nil
        else
            S.remoteHookInstalled, S.remoteHookInChain = true, true
            S.remoteEverInstalled = true
            genv.__GloryBoundRemoteHookResidue = true
        end
        S.remoteEnabled = false
        S.remoteHookState = "install error"
        S.remoteLastError = "hookmetamethod: " .. redactText(returned, 100)
        caps.remoteWhy = S.remoteLastError
        pcall(recordError, "remote-hook", returned)
        return false, S.remoteLastError
    end
    if type(returned) ~= "function" then
        -- The hook may already be installed. Keep the emergency fallback, but
        -- do not leave an active logger without a verified chain function.
        S.remoteEnabled = false
        S.remoteHookInstalled, S.remoteHookInChain, S.remoteEverInstalled = true, true, true
        S.remoteLastError = "hookmetamethod не вернул original function"
        caps.remoteWhy = S.remoteLastError
        genv.__GloryBoundRemoteHookResidue = true
        releaseRemoteHook("install missing original")
        S.remoteHookState = "install error: no original"
        pcall(recordError, "remote-hook", S.remoteLastError)
        return false, S.remoteLastError
    end

    S.remoteOriginal = returned
    S.remoteHookInstalled = true
    S.remoteHookInChain = true
    S.remoteEverInstalled = true
    S.remoteRestoreVerified = false
    S.remoteHookState = "installed; вызовов пока не зафиксировано"
    S.remoteReleaseState = ""
    caps.remoteWhy = "API использован; hook установлен"
    genv.__GloryBoundRemoteHookResidue = true
    return true
end

local function runLifecycleTests()
    local total, passed = 0, 0
    local failures = {}
    local function check(name, actual, expected)
        total = total + 1
        if actual == expected then
            passed = passed + 1
        else
            failures[#failures + 1] = string.format("%s: got %s, expected %s",
                name, tostring(actual), tostring(expected))
        end
    end

    check("install-fresh", remoteInstallDecision({
        remoteHookInChain = false, remoteEverInstalled = false, remoteRestoreVerified = false,
    }), "install")
    check("install-reuse", remoteInstallDecision({
        remoteHookInChain = true, remoteEverInstalled = true, remoteRestoreVerified = false,
    }), "reuse")
    check("install-blocked", remoteInstallDecision({
        remoteHookInChain = false, remoteEverInstalled = true, remoteRestoreVerified = false,
    }), "blocked")
    check("install-after-clean-release", remoteInstallDecision({
        remoteHookInChain = false, remoteEverInstalled = true, remoteRestoreVerified = true,
    }), "install")

    local original = function() return "original" end
    local wrapper = function() return "wrapper" end
    local foreign = function() return "foreign" end
    check("restore-safe", remoteRestoreDecision(wrapper, wrapper, original), "safe")
    check("restore-foreign", remoteRestoreDecision(foreign, wrapper, original), "foreign")
    check("restore-unknown", remoteRestoreDecision(nil, wrapper, original), "unknown")
    check("restore-no-original", remoteRestoreDecision(wrapper, wrapper, nil), "no_original")

    -- Stub chain: proves the decision helpers do not overwrite a hook on top.
    local chain = original
    local function fakeInstall(newHook)
        local previous = chain
        chain = newHook
        return previous
    end
    check("hookmetamethod-return-used", fakeInstall(wrapper) == original, true)
    check("restore-top-own", remoteRestoreDecision(chain, wrapper, original), "safe")
    fakeInstall(foreign)
    check("restore-foreign-top", remoteRestoreDecision(chain, wrapper, original), "foreign")

    local stopState, trySubscribe, release, reset = createStopLimiter(2)
    check("stop-first", trySubscribe(), true)
    check("stop-second", trySubscribe(), true)
    check("stop-third-blocked", trySubscribe(), false)
    check("stop-missed", stopState.missed, 1)
    check("stop-peak", stopState.peak, 2)
    release()
    check("stop-release", stopState.active, 1)
    check("stop-reuse", trySubscribe(), true)
    reset()
    check("stop-reset", stopState.active, 0)

    local connList = {}
    local connA, connB, connC = {}, {}, {}
    addConn(connList, connA)
    addConn(connList, connB)
    addConn(connList, connC)
    check("conn-add", #connList, 3)
    check("conn-remove", removeConn(connList, connB), true)
    check("conn-count", #connList, 2)
    check("conn-remove-again", removeConn(connList, connB), false)
    addConn(connList, nil)
    check("conn-nil-ignored", #connList, 2)

    S.lifecyclePassed = passed
    S.lifecycleTotal = total
    S.lifecycleOK = (passed == total)
    if #failures == 0 then
        say("SELFTEST", string.format("remote/lifecycle stubs %d/%d PASS", passed, total))
    else
        say("SELFTEST", string.format("remote/lifecycle stubs %d/%d FAIL", passed, total))
        for _, failure in ipairs(failures) do
            pcall(recordError, "selftest", failure)
        end
    end
end

runLifecycleTests()

-- UI helpers
local uiConns = {}
local function uiConn(c) uiConns[#uiConns + 1] = c; return c end

local function mk(class, props, parent)
    local object = Instance.new(class)
    for k, v in pairs(props or {}) do object[k] = v end
    object.Parent = parent
    return object
end

local function corner(object, radius)
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, radius); c.Parent = object
end

local function stroke(object, color, thickness)
    local s = Instance.new("UIStroke"); s.Color = color; s.Thickness = thickness or 1; s.Parent = object
end

local BG = Color3.fromRGB(18, 20, 26)
local PANEL = Color3.fromRGB(29, 32, 41)
local PANEL2 = Color3.fromRGB(36, 40, 50)
local TEXT = Color3.fromRGB(236, 239, 246)
local MUTED = Color3.fromRGB(164, 173, 189)
local LINE = Color3.fromRGB(66, 74, 92)
local GREEN = Color3.fromRGB(43, 112, 68)
local RED = Color3.fromRGB(138, 48, 48)
local BLUE = Color3.fromRGB(44, 84, 146)
local GRAY = Color3.fromRGB(58, 64, 76)
local DARKRED = Color3.fromRGB(92, 38, 38)

local viewport = (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize) or Vector2.new(800, 450)
local panelW = math.clamp(math.floor(viewport.X * 0.46), 286, 356)
if viewport.X < panelW + 16 then panelW = math.max(240, math.floor(viewport.X) - 16) end
local panelH = 264
local startX = math.max(8, math.floor((viewport.X - panelW) / 2))
local startY = math.max(8, math.min(52, math.floor(viewport.Y) - panelH - 8))

local root = mk("ScreenGui", {
    Name = "GB_Diagnostic_UI", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 999999, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Enabled = true,
}, nil)
do
    local attached = pcall(function() root.Parent = container end)
    if not attached then
        container = playerGui
        caps.gethui = false
        attached = pcall(function() root.Parent = playerGui end)
    end
    if not attached then error("[GB Diag] Не удалось создать ScreenGui.") end
end
pcall(function()
    if type(protectgui) == "function" then protectgui(root) end
end)

local main = mk("Frame", {
    Name = "Main", Position = UDim2.fromOffset(startX, startY), Size = UDim2.fromOffset(panelW, panelH),
    BackgroundColor3 = BG, BackgroundTransparency = 0.03, BorderSizePixel = 0,
    ClipsDescendants = true, Active = true,
}, root)
corner(main, 12); stroke(main, LINE, 1)

local title = mk("TextButton", {
    Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 36),
    BackgroundColor3 = PANEL, AutoButtonColor = false, BorderSizePixel = 0,
    Text = "  GB Diag", TextColor3 = TEXT, TextSize = 16,
    Font = Enum.Font.SourceSansBold, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 2,
}, main)
do
    local p = Instance.new("UIPadding"); p.PaddingLeft = UDim.new(0, 10); p.Parent = title
end

local status = mk("TextLabel", {
    Position = UDim2.fromOffset(10, 40), Size = UDim2.new(1, -20, 0, 40),
    BackgroundTransparency = 1, Text = "Готово.", TextColor3 = MUTED, TextSize = 12,
    Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 2,
}, main)

local capsLabel = mk("TextLabel", {
    Position = UDim2.fromOffset(10, 84), Size = UDim2.new(1, -20, 0, 26),
    BackgroundTransparency = 1, Text = "", TextColor3 = Color3.fromRGB(130, 142, 160),
    TextSize = 10, Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 2,
}, main)

local remoteButton = mk("TextButton", {
    Position = UDim2.new(1, -122, 0, 3), Size = UDim2.fromOffset(74, 30),
    BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "R:off", TextColor3 = TEXT,
    TextSize = 11, Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 3,
}, main)
corner(remoteButton, 7)

local collapse = mk("TextButton", {
    Position = UDim2.new(1, -42, 0, 3), Size = UDim2.fromOffset(38, 30),
    BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "-", TextColor3 = TEXT,
    TextSize = 22, Font = Enum.Font.SourceSansBold, ZIndex = 3,
}, main)
corner(collapse, 7)

local pad, gap, bH = 10, 8, 44
local bW = math.floor((panelW - pad * 2 - gap) / 2)
local y1, y2, y3 = 114, 164, 214
local function button(text, x, y, color)
    local b = mk("TextButton", {
        Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(bW, bH),
        BackgroundColor3 = color, BorderSizePixel = 0, Text = text, TextColor3 = Color3.new(1, 1, 1),
        TextSize = 15, Font = Enum.Font.SourceSansBold, TextWrapped = true, AutoButtonColor = true, ZIndex = 3,
    }, main)
    corner(b, 8)
    return b
end

local bStart = button("Начать запись", pad, y1, GREEN)
local bStop = button("Остановить запись", pad + bW + gap, y1, RED)
local bCopy = button("Копировать отчёт", pad, y2, BLUE)
local bShow = button("Показать отчёт", pad + bW + gap, y2, PANEL2)
local bClear = button("Очистить", pad, y3, GRAY)
local bClose = button("Закрыть", pad + bW + gap, y3, DARKRED)

local mini = mk("TextButton", {
    Name = "Mini", Position = UDim2.fromOffset(startX, startY), Size = UDim2.fromOffset(88, 54),
    BackgroundColor3 = BLUE, BorderSizePixel = 0, Text = "DIAG", TextColor3 = Color3.new(1, 1, 1),
    TextSize = 14, Font = Enum.Font.SourceSansBold, TextWrapped = true,
    AutoButtonColor = true, Visible = false, ZIndex = 20,
}, root)
corner(mini, 12); stroke(mini, LINE, 1)

local uiRects = { main, mini }

local function clampFrame(frame)
    local vp = (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize) or viewport
    local size = frame.AbsoluteSize
    local x = math.clamp(frame.Position.X.Offset, 0, math.max(0, vp.X - size.X))
    local y = math.clamp(frame.Position.Y.Offset, 0, math.max(0, vp.Y - size.Y))
    frame.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
end

local function draggable(frame, handle, onTap)
    local dragging, dragInput, startPos, startInput, moved = false, nil, nil, nil, false
    uiConn(handle.InputBegan:Connect(guard("drag", function(input)
        if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging, dragInput, startPos, startInput, moved = true, input, frame.Position, input.Position, false
        end
    end)))
    uiConn(UIS.InputChanged:Connect(guard("drag-move", function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.Touch and input ~= dragInput then return end
        if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
        local dx, dy = input.Position.X - startInput.X, input.Position.Y - startInput.Y
        if math.abs(dx) + math.abs(dy) > 6 then moved = true end
        frame.Position = UDim2.fromOffset(startPos.X.Offset + dx, startPos.Y.Offset + dy)
        clampFrame(frame)
    end)))
    uiConn(UIS.InputEnded:Connect(guard("drag-end", function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.Touch then
            if input ~= dragInput then return end
        elseif input.UserInputType ~= Enum.UserInputType.MouseButton1 then
            return
        end
        dragging = false
        if not moved and onTap then pcall(onTap) end
    end)))
end

draggable(main, title)
draggable(mini, mini, function()
    mini.Visible = false
    main.Position = mini.Position
    main.Visible = true
    clampFrame(main)
end)

do
    local cam = Workspace.CurrentCamera
    if cam then
        uiConn(cam:GetPropertyChangedSignal("ViewportSize"):Connect(guard("viewport", function()
            if not S.closed then clampFrame(main); clampFrame(mini) end
        end)))
    end
end

local function setCollapsed(value)
    if S.closed then return end
    if value then
        mini.Position = main.Position
        mini.Visible = true
        main.Visible = false
        clampFrame(mini)
    else
        main.Position = mini.Position
        mini.Visible = false
        main.Visible = true
        clampFrame(main)
    end
end

uiConn(collapse.Activated:Connect(guard("collapse", function() setCollapsed(true) end)))
uiConn(root.AncestryChanged:Connect(guard("ui-parent", function()
    if S.closed or root.Parent then return end
    task.delay(0.5, function()
        if S.closed or root.Parent then return end
        if not pcall(function() root.Parent = container end) then
            pcall(function() root.Parent = playerGui end)
        end
    end)
end)))

-- Shared activation list and input helpers
local obsConns = {}
local function obsConn(c) obsConns[#obsConns + 1] = c; return c end

local function disconnectList(list)
    for i = #list, 1, -1 do
        pcall(function() list[i]:Disconnect() end)
        list[i] = nil
    end
end

local function insideOwnUI(x, y)
    for _, frame in ipairs(uiRects) do
        local ok, visible, position, size = pcall(function()
            return frame.Visible, frame.AbsolutePosition, frame.AbsoluteSize
        end)
        if ok and visible and typeof(position) == "Vector2" and typeof(size) == "Vector2"
            and x >= position.X and y >= position.Y
            and x <= position.X + size.X and y <= position.Y + size.Y then
            return true
        end
    end
    return false
end

local function guiInset()
    local ok, first, second = pcall(function() return GuiService:GetGuiInset() end)
    if not ok then return 0, 0 end
    if typeof(first) == "Vector2" then return first.X, first.Y end
    if type(first) == "number" and type(second) == "number" then return first, second end
    return 0, 0
end

local function underRoot(object)
    local node = object
    for _ = 1, 20 do
        if node == root then return true end
        if not node or node == playerGui or node == container then return false end
        node = node.Parent
    end
    return false
end

local function visibleChain(button)
    local node = button
    for _ = 1, 12 do
        if not node or node == playerGui or node == container then break end
        local ok, visible = pcall(function() return node.Visible end)
        if ok and visible == false then return false end
        node = node.Parent
    end
    return true
end

local function hitTest(x, y)
    local ok, objects = pcall(function() return playerGui:GetGuiObjectsAtPosition(x, y) end)
    if not ok then return nil, false end
    if objects == nil then return nil, true, 0 end
    if type(objects) ~= "table" then return nil, false end
    local chosen, count, own = nil, 0, false
    for _, object in ipairs(objects) do
        if underRoot(object) then
            own = true
        else
            local isButton = false
            pcall(function() isButton = object:IsA("GuiButton") end)
            if isButton and visibleChain(object) then
                count = count + 1
                if not chosen then chosen = object end
            end
        end
    end
    if own then return nil, true, count end
    return chosen, true, count
end

local hitFailures = 0
local function buttonAt(position)
    local insetX, insetY = guiInset()
    local chosen, worked, count = hitTest(position.X, position.Y)
    if worked then
        hitFailures = 0
        caps.hitTest = true
        caps.inputMode = "GetGuiObjectsAtPosition"
        if chosen then return chosen, count, caps.inputMode end
        if insetX ~= 0 or insetY ~= 0 then
            local secondChosen, ignored
            secondChosen, ignored, count = hitTest(position.X + insetX, position.Y + insetY)
            if secondChosen then return secondChosen, count, caps.inputMode end
        end
        return nil, 0, caps.inputMode
    end
    hitFailures = hitFailures + 1
    if hitFailures >= 3 then
        caps.hitTest = false
        caps.inputMode = "недоступен (нет hit-test)"
    end
    return nil, 0, caps.inputMode
end

local function buttonInfo(button)
    local className = "GuiButton"
    pcall(function() className = button.ClassName end)
    return safeObjectId(button, "B"), clean(className, 24)
end

local touchSessions, keySessions = {}, {}

local function setupInput()
    touchSessions, keySessions = {}, {}
    S.inputOK = false
    obsConn(UIS.InputBegan:Connect(guard("input-begin", function(input, gameProcessed)
        if not S.rec then return end
        local kind = input.UserInputType
        if kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1 then
            local ix, iy = guiInset()
            if insideOwnUI(input.Position.X, input.Position.Y)
                or insideOwnUI(input.Position.X + ix, input.Position.Y + iy) then return end
            local button, count, mode = buttonAt(input.Position)
            if button then
                local buttonId, className = buttonInfo(button)
                local session = { id = buttonId, class = className, start = os.clock(), logged = false,
                    kind = kind == Enum.UserInputType.Touch and "touch" or "click" }
                touchSessions[input] = session
                if allow("input", buttonId, 8, 18) then
                    session.logged = true
                    say("BTN_DOWN", string.format("%s %s class=%s candidates=%d mode=%s",
                        session.kind, buttonId, className, count, mode))
                end
            elseif kind == Enum.UserInputType.Touch then
                S.unmapped = S.unmapped + 1
            end
        elseif kind == Enum.UserInputType.Keyboard and not gameProcessed then
            if input.KeyCode ~= Enum.KeyCode.Unknown then
                local key = tostring(input.KeyCode)
                local session = { key = key, start = os.clock(), logged = false }
                keySessions[input] = session
                if allow("key", key, 6, 12) then
                    session.logged = true
                    say("KEY_DOWN", key .. " (keyboard)")
                end
            end
        end
    end)))
    obsConn(UIS.InputEnded:Connect(guard("input-end", function(input)
        if not S.rec then return end
        local session = touchSessions[input]
        if session then
            touchSessions[input] = nil
            if session.logged and allow("input", session.id, 8, 18) then
                say("BTN_UP", string.format("%s %s class=%s held=%dms",
                    session.kind, session.id, session.class,
                    math.floor((os.clock() - session.start) * 1000)))
            end
            return
        end
        local key = keySessions[input]
        if key then
            keySessions[input] = nil
            if key.logged and allow("key", key.key, 6, 12) then
                say("KEY_UP", string.format("%s held=%dms", key.key,
                    math.floor((os.clock() - key.start) * 1000)))
            end
        end
    end)))
    S.inputOK = true
    if not caps.hitTest then say("SYS", "GetGuiObjectsAtPosition недоступен; кнопки не определяются.") end
    if not caps.touch and not UIS.MouseEnabled then say("SYS", "TouchEnabled/MouseEnabled=false.") end
end

-- Character tracking
local currentChar, currentHum, currentRoot, currentAnimator
local charConns = {}
local watchedAttrs = setmetatable({}, { __mode = "k" })
local playerStopSubs = setmetatable({}, { __mode = "k" })
local playerStopState, tryPlayerStop, releasePlayerStop, resetPlayerStop = createStopLimiter(
    MAX_PLAYER_ANIM_STOPS,
    function(state)
        S.animEndsMissed = state.missed
        if state.missed == 1 then
            say("ANIM", string.format("ANIMEND пропущены: достигнут лимит %d активных подписок", MAX_PLAYER_ANIM_STOPS))
        end
    end
)

local function setRoot(root, source)
    if root and not root.Parent then root = nil end
    if currentRoot == root then
        if not root and not S.rootMissing then
            S.rootMissing = true
            say("ROOT", "not found; движение и поиск объектов приостановлены")
        end
        return
    end
    currentRoot = root
    if root then
        S.rootFoundEver = true
        S.rootSource = source or "?"
        S.rootChanges = S.rootChanges + 1
        S.rootLastAt = os.clock()
        S.rootMissing = false
        say("ROOT", string.format("found src=%s pos=%s changes=%d",
            clean(source, 24), posText(root), S.rootChanges))
        queueEnemyScan(0.2)
    elseif not S.rootMissing then
        S.rootMissing = true
        say("ROOT", "lost/not found; движение и поиск объектов приостановлены")
    end
end

local function clearChar()
    disconnectList(charConns)
    watchedAttrs = setmetatable({}, { __mode = "k" })
    playerStopSubs = setmetatable({}, { __mode = "k" })
    resetPlayerStop()
    currentChar, currentHum, currentRoot, currentAnimator = nil, nil, nil, nil
    S.rootMissing = false
end

local function addChar(c) return addConn(charConns, c) end

local IGNORE_ATTR = {
    cash = true, coin = true, coins = true, gold = true, gems = true, gem = true, money = true,
    xp = true, exp = true, level = true, rebirth = true, rebirths = true, kills = true, deaths = true,
    wins = true, losses = true, points = true, streak = true, currency = true,
}

local function ignoredAttr(name)
    local lower = string.lower(tostring(name))
    if IGNORE_ATTR[lower] then return true end
    if sensitiveWord(name) then return true end
    if lower:find("currency", 1, true) or lower:find("balance", 1, true) then return true end
    return false
end

local function watchAttrs(instance, label, list)
    if watchedAttrs[instance] then return end
    local handler = guard("attr", function(name)
        if not S.rec or ignoredAttr(name) then return end
        if not allow("attr", label .. "." .. tostring(name), 4, 12) then return end
        local value = instance:GetAttribute(name)
        say("ATTR", string.format("%s %s=%s", label, clean(name, 30), fmtVal(value, 0)))
    end)
    local ok, connection = pcall(function() return instance.AttributeChanged:Connect(handler) end)
    if ok and connection then
        watchedAttrs[instance] = true
        S.attrOK = true
        list[#list + 1] = connection
    else
        pcall(recordError, "attr", connection)
    end
end

local function animInfo(track)
    local id = "?"
    local length, speed, priority, looped = 0, 1, "?", false
    pcall(function()
        local anim = track.Animation
        if anim then id = anim.AnimationId or "?" end
    end)
    pcall(function() length = track.Length end)
    pcall(function() speed = track.Speed end)
    pcall(function() priority = track.Priority end)
    pcall(function() looped = track.Looped end)
    return {
        id = clean(id, 70),
        text = string.format("id=%s len=%s speed=%s prio=%s loop=%s",
            clean(id, 70), n(length), n(speed), enumText(priority), tostring(looped)),
    }
end

local function subscribePlayerAnimEnd(track, info, started, preexisting)
    if playerStopSubs[track] then return end
    if not tryPlayerStop() then return end
    local finished = false
    local stopConn
    local ok, err = pcall(function()
        stopConn = track.Stopped:Connect(guard("anim-end", function()
            if finished then return end
            finished = true
            playerStopSubs[track] = nil
            releasePlayerStop()
            removeConn(charConns, stopConn)
            if S.rec then
                local timePos = 0
                pcall(function() timePos = track.TimePosition end)
                say("ANIMEND", string.format("%sid=%s after=%dms tPos=%s",
                    preexisting and "pre " or "", info.id,
                    math.floor((os.clock() - started) * 1000), n(timePos)))
            end
            if stopConn then pcall(function() stopConn:Disconnect() end) end
        end))
    end)
    if not ok or not stopConn then
        if not finished then releasePlayerStop() end
        playerStopSubs[track] = nil
        pcall(recordError, "anim-end-subscribe", err or stopConn)
    elseif finished then
        pcall(function() stopConn:Disconnect() end)
    else
        playerStopSubs[track] = true
        addChar(stopConn)
    end
end

local function logPlayerActiveTracks(anim)
    local ok, tracks = pcall(function() return anim:GetPlayingAnimationTracks() end)
    if not ok or type(tracks) ~= "table" then
        S.animPreexistingCheck = false
        say("CHAR", "preexisting-анимации не проверены: GetPlayingAnimationTracks недоступен")
        return
    end
    S.animPreexistingCheck = true
    S.animPreexisting = S.animPreexisting + #tracks
    if #tracks > 0 then
        say("ANIM", string.format("at_bind active_tracks=%d (могли начаться до наблюдения)", #tracks))
    end
    for index, track in ipairs(tracks) do
        local info = animInfo(track)
        if index <= 4 then
            say("ANIM", "preexisting " .. info.text)
        end
        subscribePlayerAnimEnd(track, info, os.clock(), true)
    end
    if #tracks > 4 then
        say("ANIM", "preexisting +" .. (#tracks - 4) .. " (свернуто)")
    end
end

local function bindAnimator(anim)
    if not anim or currentAnimator == anim then return end
    currentAnimator = anim
    local ok, conn = pcall(function()
        return anim.AnimationPlayed:Connect(guard("anim", function(track)
            if not S.rec or not allow("anim", "player", 20, 30) then return end
            local info = animInfo(track)
            say("ANIM", "start " .. info.text)
            subscribePlayerAnimEnd(track, info, os.clock(), false)
        end))
    end)
    if ok and conn then
        S.everAnim = true
        say("CHAR", "animator bound")
        addChar(conn)
        logPlayerActiveTracks(anim)
    else
        S.animatorMissing = true
        pcall(recordError, "animator", conn)
    end
end

local function watchProp(humanoid, property)
    pcall(function()
        addChar(humanoid:GetPropertyChangedSignal(property):Connect(guard("hprop", function()
            if not S.rec or not allow("hprop", property, 5, 10) then return end
            local value
            pcall(function() value = humanoid[property] end)
            say("HPROP", property .. "=" .. n(value))
        end)))
    end)
end

local function bindHumanoid(humanoid)
    if not humanoid or currentHum == humanoid then return end
    currentHum = humanoid
    setRoot(rootOf(currentChar, humanoid), "humanoid-bind")
    S.everHuman = true
    S.lastHP = humanoid.Health
    local state = "?"
    pcall(function() state = enumText(humanoid:GetState()) end)
    say("CHAR", string.format("humanoid hp=%s/%s state=%s", n(humanoid.Health), n(humanoid.MaxHealth), state))

    pcall(function()
        addChar(humanoid:GetPropertyChangedSignal("RootPart"):Connect(guard("root-humanoid", function()
            if S.rec then setRoot(rootOf(currentChar, humanoid), "humanoid.RootPart") end
        end)))
    end)

    addChar(humanoid.HealthChanged:Connect(guard("hp", function(newHealth)
        if not S.rec or not allow("hp", "player", 20, 20) then return end
        local old = S.lastHP
        S.lastHP = newHealth
        say("HP", string.format("hp=%s max=%s delta=%s", n(newHealth), n(humanoid.MaxHealth),
            type(old) == "number" and deltaText(newHealth - old) or "?"))
    end)))
    addChar(humanoid.StateChanged:Connect(guard("hstate", function(oldState, newState)
        if not S.rec or not allow("hstate", "player", 15, 15) then return end
        say("HSTATE", string.format("%s -> %s hp=%s", enumText(oldState), enumText(newState), n(humanoid.Health)))
    end)))
    addChar(humanoid.Died:Connect(guard("died", function()
        if not S.rec then return end
        S.deaths = S.deaths + 1
        S.pending = true
        S.lastDeath = os.clock()
        say("DEATH", string.format("died hp=0 pos=%s", posText(currentRoot)))
    end)))

    for _, property in ipairs({ "WalkSpeed", "JumpPower", "JumpHeight", "MaxHealth" }) do
        watchProp(humanoid, property)
    end
    pcall(function() watchAttrs(humanoid, "hum", charConns) end)

    local animator
    pcall(function() animator = humanoid:FindFirstChildOfClass("Animator") end)
    if animator then
        bindAnimator(animator)
    else
        addChar(humanoid.ChildAdded:Connect(guard("animator-wait", function(child)
            if not S.rec then return end
            local isAnimator = false
            pcall(function() isAnimator = child:IsA("Animator") end)
            if isAnimator then bindAnimator(child) end
        end)))
        local ownHum = humanoid
        task.delay(8, guard("animator-missing", function()
            if S.rec and currentHum == ownHum and not currentAnimator then
                S.animatorMissing = true
                say("CHAR", "Animator не найден за 8с; анимации могут быть недоступны")
            end
        end))
    end
end

local function bindTool(tool, initial)
    if not S.rec then return end
    S.everTool = true
    local toolId = safeObjectId(tool, "TOOL")
    local className = "Tool"
    pcall(function() className = tool.ClassName end)
    say("TOOL", string.format("%s %s class=%s", initial and "initial" or "equip",
        toolId, clean(className, 20)))
    pcall(function() watchAttrs(tool, "tool:" .. toolId, charConns) end)
end

local function bindChar(character)
    if not character or not S.rec then return end
    local wasRespawn = S.pending
    local deathAt = S.lastDeath
    clearChar()
    currentChar = character
    if wasRespawn then
        S.respawns = S.respawns + 1
        S.pending = false
        say("RESPAWN", "after " .. math.floor(((deathAt and (os.clock() - deathAt)) or 0) * 1000) .. "ms")
    end

    addChar(character.ChildAdded:Connect(guard("root-child-added", function(child)
        if not S.rec then return end
        local isRoot = false
        pcall(function()
            isRoot = child == character.PrimaryPart or child.Name == "HumanoidRootPart"
        end)
        if isRoot then setRoot(rootOf(character, currentHum), "child-added") end
    end)))
    addChar(character.ChildRemoved:Connect(guard("root-child-removed", function(child)
        if not S.rec then return end
        local isRoot = false
        pcall(function()
            isRoot = child == currentRoot or child.Name == "HumanoidRootPart"
        end)
        if isRoot then setRoot(rootOf(character, currentHum), "child-removed") end
    end)))
    pcall(function()
        addChar(character:GetPropertyChangedSignal("PrimaryPart"):Connect(guard("root-primary", function()
            if S.rec then setRoot(rootOf(character, currentHum), "primary-part") end
        end)))
    end)

    local humanoid
    pcall(function() humanoid = character:FindFirstChildOfClass("Humanoid") end)
    say("CHAR", string.format("%s humanoid=%s", wasRespawn and "respawn" or "spawn", tostring(humanoid ~= nil)))
    if humanoid then
        bindHumanoid(humanoid)
    else
        setRoot(rootOf(character, nil), "bind-model")
        addChar(character.ChildAdded:Connect(guard("char-humanoid", function(child)
            if not S.rec then return end
            local isHumanoid = false
            pcall(function() isHumanoid = child:IsA("Humanoid") end)
            if isHumanoid then bindHumanoid(child) end
        end)))
    end
    pcall(function() watchAttrs(character, "char", charConns) end)

    addChar(character.ChildAdded:Connect(guard("tool-add", function(child)
        if not S.rec then return end
        local isTool = false
        pcall(function() isTool = child:IsA("Tool") end)
        if isTool then bindTool(child, false) end
    end)))
    addChar(character.ChildRemoved:Connect(guard("tool-remove", function(child)
        if not S.rec then return end
        local isTool = false
        pcall(function() isTool = child:IsA("Tool") end)
        if isTool then say("TOOL", "unequip " .. safeObjectId(child, "TOOL")) end
    end)))
    for _, child in ipairs(character:GetChildren()) do
        local isTool = false
        pcall(function() isTool = child:IsA("Tool") end)
        if isTool then bindTool(child, true) end
    end
    queueEnemyScan(0.2)
end

-- Enemy tracking
local enemies, enemyByModel, enemyCounter = {}, {}, 0

local function enemyDist(enemy)
    if not currentRoot or not enemy.root then return nil end
    local ok, ep = pcall(function() return enemy.root.Position end)
    local ok2, pp = pcall(function() return currentRoot.Position end)
    if not ok or not ok2 or typeof(ep) ~= "Vector3" or typeof(pp) ~= "Vector3" then return nil end
    return math.sqrt((ep.X - pp.X) ^ 2 + (ep.Z - pp.Z) ^ 2)
end

local function clearEnemy(enemy, silent)
    if not enemy then return end
    local present = false
    for i = #enemies, 1, -1 do
        if enemies[i] == enemy then
            table.remove(enemies, i)
            present = true
        end
    end
    if enemyByModel[enemy.model] == enemy then
        enemyByModel[enemy.model] = nil
        present = true
    end
    if not present then return end
    disconnectList(enemy.conns)
    enemy.stopSubs = setmetatable({}, { __mode = "k" })
    if not silent and S.rec then say("TRACK", enemy.label .. " lost") end
end

local function clearEnemies(silent)
    while #enemies > 0 do clearEnemy(enemies[#enemies], silent) end
end

local function bindEnemy(model, humanoid, distance)
    enemyCounter = enemyCounter + 1
    local label = "T" .. enemyCounter
    local kind = "npc"
    local isPlayerModel = false
    pcall(function() isPlayerModel = Players:GetPlayerFromCharacter(model) ~= nil end)
    if isPlayerModel then kind = "player" end
    local enemy = {
        model = model, hum = humanoid, label = label, kind = kind, conns = {},
        root = rootOf(model, humanoid), lastHP = humanoid.Health, lastSample = os.clock(),
        animator = nil, stopSubs = setmetatable({}, { __mode = "k" }),
    }
    enemy.stopState, enemy.tryStop, enemy.releaseStop = createStopLimiter(
        MAX_TRACK_ANIM_STOPS,
        function(state)
            S.enemyEndsMissed = S.enemyEndsMissed + 1
            if state.missed == 1 then
                say("TRACK", label .. " TANIMEND пропущены: лимит активных подписок")
            end
        end
    )
    enemies[#enemies + 1] = enemy
    enemyByModel[model] = enemy
    S.everEnemy = true
    if kind == "player" then S.trackedPlayers = S.trackedPlayers + 1
    else S.trackedNPCs = S.trackedNPCs + 1 end
    say("TRACK", string.format("%s bind kind=%s d=%.1f", label, kind, distance))

    addConn(enemy.conns, humanoid.HealthChanged:Connect(guard("track-hp", function(newHP)
        if not S.rec or not enemyByModel[model] then return end
        local old = enemy.lastHP
        enemy.lastHP = newHP
        if allow("thp", label, 10, 20) then
            say("THP", string.format("%s hp=%s delta=%s", label, n(newHP), deltaText(newHP - old)))
        end
    end)))
    addConn(enemy.conns, humanoid.Died:Connect(guard("track-died", function()
        if not S.rec or not enemyByModel[model] then return end
        local distanceNow = enemyDist(enemy)
        say("TDEATH", string.format("%s died d=%s pos=%s", label,
            distanceNow and string.format("%.1f", distanceNow) or "?", posText(enemy.root)))
    end)))

    local function subscribeTrackEnd(track, info, started, preexisting)
        if enemy.stopSubs[track] then return end
        if not enemy.tryStop() then return end
        local finished = false
        local stopConn
        local ok, err = pcall(function()
            stopConn = track.Stopped:Connect(guard("track-anim-end", function()
                if finished then return end
                finished = true
                enemy.stopSubs[track] = nil
                enemy.releaseStop()
                removeConn(enemy.conns, stopConn)
                if S.rec and enemyByModel[model] then
                    say("TANIMEND", string.format("%s%s id=%s after=%dms", label,
                        preexisting and " pre" or "", info.id,
                        math.floor((os.clock() - started) * 1000)))
                end
                if stopConn then pcall(function() stopConn:Disconnect() end) end
            end))
        end)
        if not ok or not stopConn then
            if not finished then enemy.releaseStop() end
            enemy.stopSubs[track] = nil
            pcall(recordError, "track-anim-end-subscribe", err or stopConn)
        elseif finished then
            pcall(function() stopConn:Disconnect() end)
        else
            enemy.stopSubs[track] = true
            addConn(enemy.conns, stopConn)
        end
    end

    local function logTrackActiveTracks(anim)
        local ok, tracks = pcall(function() return anim:GetPlayingAnimationTracks() end)
        if not ok or type(tracks) ~= "table" then
            say("TRACK", label .. " preexisting-анимации не проверены (API недоступен)")
            return
        end
        if #tracks > 0 then
            S.trackPreexisting = S.trackPreexisting + #tracks
            say("TANIM", string.format("%s at_bind active_tracks=%d (могли начаться до наблюдения)",
                label, #tracks))
        end
        for index, track in ipairs(tracks) do
            local info = animInfo(track)
            if index <= 4 then
                local distanceNow = enemyDist(enemy)
                say("TANIM", label .. " preexisting d=" ..
                    (distanceNow and string.format("%.1f", distanceNow) or "?") .. " " .. info.text)
            end
            subscribeTrackEnd(track, info, os.clock(), true)
        end
        if #tracks > 4 then
            say("TANIM", label .. " preexisting +" .. (#tracks - 4) .. " (свернуто)")
        end
    end

    local function bindEnemyAnimator(anim)
        if not anim or enemy.animator == anim or not enemyByModel[model] then return end
        enemy.animator = anim
        local ok, conn = pcall(function()
            return anim.AnimationPlayed:Connect(guard("track-anim", function(track)
                if not S.rec or not enemyByModel[model] or not allow("tanim", label, 10, 20) then return end
                local info = animInfo(track)
                local distanceNow = enemyDist(enemy)
                say("TANIM", label .. string.format(" start d=%s ",
                    distanceNow and string.format("%.1f", distanceNow) or "?") .. info.text)
                subscribeTrackEnd(track, info, os.clock(), false)
            end))
        end)
        if ok and conn then
            addConn(enemy.conns, conn)
            logTrackActiveTracks(anim)
        else
            S.enemyAnimatorMissing = true
            pcall(recordError, "track-animator", conn)
        end
    end

    local animator
    pcall(function() animator = humanoid:FindFirstChildOfClass("Animator") end)
    if animator then
        bindEnemyAnimator(animator)
    else
        S.enemyAnimatorMissing = true
        say("TRACK", label .. " Animator не найден")
        addConn(enemy.conns, humanoid.ChildAdded:Connect(guard("track-anim-wait", function(child)
            if not S.rec or not enemyByModel[model] then return end
            local isAnimator = false
            pcall(function() isAnimator = child:IsA("Animator") end)
            if isAnimator then bindEnemyAnimator(child) end
        end)))
    end
end

local function sampleEnemy(enemy)
    if not enemyByModel[enemy.model] or not S.rec then return end
    local hp = 0
    pcall(function() hp = enemy.hum.Health end)
    if not enemy.model.Parent or not enemy.hum.Parent or hp <= 0 then
        clearEnemy(enemy, true)
        return
    end
    enemy.root = rootOf(enemy.model, enemy.hum) or enemy.root
    if not enemy.root or not currentRoot then return end
    local okE, ep = pcall(function() return enemy.root.Position end)
    local okP, pp = pcall(function() return currentRoot.Position end)
    if not okE or not okP or typeof(ep) ~= "Vector3" or typeof(pp) ~= "Vector3" then return end

    local dx, dz = ep.X - pp.X, ep.Z - pp.Z
    local horizontal = Vector3.new(dx, 0, dz)
    local distance = horizontal.Magnitude
    if distance > RADIUS + 15 then clearEnemy(enemy, false); return end
    local now = os.clock()
    if now - enemy.lastSample < TRACK_SAMPLE then return end
    enemy.lastSample = now

    local az, face = 0, 0
    local okLook, myLook = pcall(function() return currentRoot.CFrame.LookVector end)
    if okLook and typeof(myLook) == "Vector3" and distance > 0.05 then
        local flat = Vector3.new(myLook.X, 0, myLook.Z)
        if flat.Magnitude > 0.01 then
            flat = flat.Unit
            local dot = math.clamp(flat:Dot(horizontal.Unit), -1, 1)
            az = math.deg(math.acos(dot))
            if flat:Cross(Vector3.new(0, 1, 0)):Dot(horizontal.Unit) < 0 then az = -az end
        end
    end
    local okEL, enemyLook = pcall(function() return enemy.root.CFrame.LookVector end)
    if okEL and typeof(enemyLook) == "Vector3" and distance > 0.05 then
        local flat = Vector3.new(enemyLook.X, 0, enemyLook.Z)
        if flat.Magnitude > 0.01 then
            face = math.deg(math.acos(math.clamp(flat.Unit:Dot(-horizontal.Unit), -1, 1)))
        end
    end
    local speed = 0
    pcall(function()
        local v = enemy.root.AssemblyLinearVelocity
        if typeof(v) == "Vector3" then speed = math.sqrt(v.X * v.X + v.Z * v.Z) end
    end)
    say("TDIST", string.format("%s d=%.1f az=%.0f face=%.0f spd=%.1f hp=%s pos=%s",
        enemy.label, distance, az, face, speed, n(hp), posText(enemy.root)))
end

local function scanEnemies()
    if not S.rec or not currentRoot then return end
    local candidates, seen, visited, scanned = {}, {}, 0, 0
    local function consider(instance)
        if scanned >= 1200 or seen[instance] then return end
        seen[instance] = true
        scanned = scanned + 1
        if instance == currentChar then return end
        local isModel = false
        pcall(function() isModel = instance:IsA("Model") end)
        if not isModel then return end
        if visited >= 500 then return end
        visited = visited + 1
        local humanoid
        pcall(function() humanoid = instance:FindFirstChildOfClass("Humanoid") end)
        if not humanoid then return end
        local root = rootOf(instance, humanoid)
        if not root then return end
        local hp = 0
        pcall(function() hp = humanoid.Health end)
        if hp <= 0 then return end
        local okR, p = pcall(function() return root.Position end)
        local okP, pp = pcall(function() return currentRoot.Position end)
        if not okR or not okP or typeof(p) ~= "Vector3" or typeof(pp) ~= "Vector3" then return end
        local distance = math.sqrt((p.X - pp.X) ^ 2 + (p.Z - pp.Z) ^ 2)
        if distance <= RADIUS then
            candidates[#candidates + 1] = { model = instance, hum = humanoid, distance = distance }
        end
    end
    for _, child in ipairs(Workspace:GetChildren()) do
        consider(child)
        local isFolder = false
        pcall(function() isFolder = child:IsA("Folder") end)
        if isFolder then
            local nestedCount = 0
            for _, nested in ipairs(child:GetChildren()) do
                nestedCount = nestedCount + 1
                if nestedCount > 300 then break end
                consider(nested)
            end
        end
    end
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player and other.Character then consider(other.Character) end
    end
    table.sort(candidates, function(a, b) return a.distance < b.distance end)

    local wanted = {}
    local limit = math.min(MAX_TRACKED, #candidates)
    for i = 1, limit do wanted[candidates[i].model] = candidates[i] end
    local tracked = {}
    for _, enemy in ipairs(enemies) do tracked[#tracked + 1] = enemy end
    for _, enemy in ipairs(tracked) do
        if not wanted[enemy.model] then clearEnemy(enemy, false) end
    end
    for i = 1, limit do
        if #enemies >= MAX_TRACKED then break end
        local candidate = candidates[i]
        if not enemyByModel[candidate.model] then
            local ok, err = pcall(bindEnemy, candidate.model, candidate.hum, candidate.distance)
            if not ok then
                pcall(recordError, "track-bind", err)
                for i = #enemies, 1, -1 do
                    if enemies[i] and enemies[i].model == candidate.model then
                        clearEnemy(enemies[i], true)
                    end
                end
            end
        end
    end
end

local function setupEnemyWatchers(generation)
    S.enemyWatchers = 1
    local folderWatchers = 0
    local function watchFolder(folder)
        if not folder or folderWatchers >= TRACK_WATCH_LIMIT then return end
        folderWatchers = folderWatchers + 1
        S.enemyWatchers = S.enemyWatchers + 1
        obsConn(folder.ChildAdded:Connect(guard("track-folder-spawn", function(child)
            if not S.rec or S.gen ~= generation then return end
            local isModel = false
            pcall(function() isModel = child:IsA("Model") end)
            if isModel then queueEnemyScan() end
        end)))
    end

    obsConn(Workspace.ChildAdded:Connect(guard("track-workspace-spawn", function(child)
        if not S.rec or S.gen ~= generation then return end
        local isModel, isFolder = false, false
        pcall(function()
            isModel = child:IsA("Model")
            isFolder = child:IsA("Folder")
        end)
        if isFolder then watchFolder(child) end
        if isModel or isFolder then queueEnemyScan() end
    end)))

    for _, child in ipairs(Workspace:GetChildren()) do
        local isFolder = false
        pcall(function() isFolder = child:IsA("Folder") end)
        if isFolder then watchFolder(child) end
    end
    S.enemyFolders = folderWatchers
    say("TRACK", string.format("watchers=%d folders=%d debounce=%dms periodic=%dms",
        S.enemyWatchers, folderWatchers, math.floor(TRACK_SCAN_EVENT_DELAY * 1000),
        math.floor(TRACK_SCAN * 1000)))
    queueEnemyScan(0)
end

local function enemyLoop(generation)
    task.spawn(function()
        local lastScan = -1000
        while S.rec and S.gen == generation and not S.closed do
            local now = os.clock()
            local wantedAt = S.enemyScanWantedAt
            local shouldScan = false
            if wantedAt and now >= wantedAt and now - lastScan >= TRACK_SCAN_MIN_GAP then
                shouldScan = true
                S.enemyScanWantedAt = nil
            elseif now - lastScan >= TRACK_SCAN then
                shouldScan = true
            end
            if shouldScan then
                lastScan = now
                S.enemyScanCount = S.enemyScanCount + 1
                local ok, err = pcall(scanEnemies)
                if not ok then pcall(recordError, "track-scan", err) end
            end
            for i = #enemies, 1, -1 do
                local enemy = enemies[i]
                if enemy then
                    local ok, err = pcall(sampleEnemy, enemy)
                    if not ok then pcall(recordError, "track-sample", err) end
                end
            end
            task.wait(0.25)
        end
    end)
end

local function motionLoop(generation)
    task.spawn(function()
        local fast, lastBurst = false, 0
        while S.rec and S.gen == generation and not S.closed do
            task.wait(0.2)
            if not S.rec or S.gen ~= generation then break end
            if currentChar then
                local candidate = rootOf(currentChar, currentHum)
                if candidate ~= currentRoot then setRoot(candidate, "periodic") end
            end
            if currentRoot and currentRoot.Parent and currentHum and currentHum.Health > 0 then
                local ok, velocity = pcall(function() return currentRoot.AssemblyLinearVelocity end)
                if ok and typeof(velocity) == "Vector3" then
                    local speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
                    local now = os.clock()
                    if speed >= 45 and not fast and now - lastBurst >= 0.5 then
                        fast, lastBurst = true, now
                        if allow("motion", "burst", 4, 8) then
                            say("MOVE", string.format("heuristic speed burst h=%.0f vy=%.0f", speed, velocity.Y))
                        end
                    elseif speed <= 12 and fast then
                        fast = false
                        if allow("motion", "stop", 4, 8) then
                            say("MOVE", "heuristic speed burst end")
                        end
                    end
                end
            else
                fast = false
            end
        end
    end)
end

-- Report and viewer
local viewer, viewerText, viewerPages, viewerPage = nil, nil, {}, 1
local viewerScroll, viewerTextLabel, viewerPageLabel, viewerInfo, viewerPrev, viewerNext

local function paginate(text, perPage)
    local pages, current = {}, {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        current[#current + 1] = line
        if #current >= perPage then pages[#pages + 1] = table.concat(current, "\n"); current = {} end
    end
    if #current > 0 or #pages == 0 then pages[#pages + 1] = table.concat(current, "\n") end
    return pages
end

local function showPage(page)
    if not viewer or #viewerPages == 0 then return end
    viewerPage = math.clamp(page, 1, #viewerPages)
    viewerTextLabel.Text = viewerPages[viewerPage]
    viewerPageLabel.Text = string.format("Стр. %d / %d", viewerPage, #viewerPages)
    viewerPrev.Active = viewerPage > 1
    viewerPrev.BackgroundTransparency = viewerPage > 1 and 0 or 0.45
    viewerNext.Active = viewerPage < #viewerPages
    viewerNext.BackgroundTransparency = viewerPage < #viewerPages and 0 or 0.45
    if viewerScroll then viewerScroll.CanvasPosition = Vector2.new(0, 0) end
end

local function openViewer(text, info)
    if not viewer then return end
    viewerText = text or ""
    viewerPages = paginate(viewerText, 110)
    viewerInfo.Text = clean(info or "", 220)
    viewer.Visible = true
    showPage(1)
end

local function closeViewer()
    if viewer then viewer.Visible = false end
    viewerText, viewerPages = nil, {}
end

local function tryCopy(text)
    if not setClip then
        caps.clipboardOK = false
        caps.clipboardErr = "setclipboard/toclipboard отсутствуют"
        return false, caps.clipboardErr
    end
    local ok, err = pcall(setClip, text)
    caps.clipboardOK = ok
    caps.clipboardErr = ok and nil or redactText(err, 120)
    return ok, caps.clipboardErr
end

local function trySave(text)
    if type(writefile) ~= "function" then
        caps.writeOK = false
        caps.writeErr = "writefile отсутствует"
        return nil, caps.writeErr
    end
    local okDate, dateValue = pcall(os.date, "%Y%m%d_%H%M%S")
    local stamp = (okDate and dateValue) or tostring(math.floor(T0))
    local name = string.format("GloryBound_diag_%s_%d.txt", stamp, math.random(100, 999))
    local ok, err = pcall(writefile, name, text)
    caps.writeOK = ok
    caps.writeErr = ok and nil or redactText(err, 120)
    return ok and name or nil, caps.writeErr
end

local function buildReport()
    local out = {}
    local function add(line) out[#out + 1] = line end
    local now = os.clock()
    local recMs = 0
    for _, segment in ipairs(S.segs) do
        local stopAt = segment.stop or (S.rec and now) or nil
        if stopAt then recMs = recMs + (stopAt - segment.start) end
    end
    local skipParts = {}
    for group, count in pairs(S.skips) do skipParts[#skipParts + 1] = group .. "=" .. count end
    table.sort(skipParts)

    add("=== GloryBound — диагностический отчёт v" .. VERSION .. " ===")
    add("PlaceId: " .. PLACE_ID)
    add("Экзекьютор: " .. caps.executor)
    add("Старт скрипта (UTC): " .. WALL_START)
    add("Шкала: T+мс от запуска скрипта, единая для всех событий")
    add(string.format("Отчёт сформирован: T+%dms", math.floor((now - T0) * 1000)))
    add(string.format("Запись: %s; суммарно %s", S.rec and "ИДЁТ" or "ОСТАНОВЛЕНА", clockText(recMs * 1000)))
    add(string.format("Журнал: сохранено %d, всего %d, вытеснено %d (лимит %d)",
        S.count, S.total, S.dropped, CAP))
    if S.firstDrop then add(string.format("Первое вытеснение: T+%dms", S.firstDrop)) end
    add(string.format("Пропущено лимитами: %d%s", skipTotal(),
        #skipParts > 0 and (" (" .. table.concat(skipParts, ", ") .. ")") or ""))
    add(string.format("Смертей: %d; респавнов: %d; ошибок: %d; очисток: %d",
        S.deaths, S.respawns, S.errCount, S.clears))
    if S.lastDeath then add(string.format("Последняя смерть: T+%dms", math.floor((S.lastDeath - T0) * 1000))) end

    local trackConnCount = 0
    for _, tracked in ipairs(enemies) do trackConnCount = trackConnCount + #tracked.conns end

    add("")
    add("=== Возможности (наличие / установка / факт наблюдения) ===")
    add(string.format("[%s] Сериализатор: self-tests=%d/%d; строки remote/атрибутов по умолчанию маскируются",
        S.serializerOK and "OK" or "FAIL", S.serializerPassed or 0, S.serializerTotal or 0))
    add(string.format("[%s] ID строк: %d/%d, overflow=%d, long=%d; ID объектов: %d/%d, overflow=%d; локально, без значений",
        (S.stringIdOverflow == 0 and S.objectIdOverflow == 0) and "OK" or "WARN",
        S.stringIdCount, STRING_ID_CAP, S.stringIdOverflow, S.stringIdLong,
        S.objectIdCount, OBJECT_ID_CAP, S.objectIdOverflow))
    add(string.format("[%s] Анимации: animator=%s, ANIM=%d, ANIMEND=%d, active_stop=%d/%d, peak=%d, missed=%d, preexisting=%d, conns=%d",
        (S.tags.ANIM or 0) > 0 and "OK" or (S.everAnim and "набл" or "--"),
        S.everAnim and "подключён" or "нет", S.tags.ANIM or 0, S.tags.ANIMEND or 0,
        playerStopState.active, MAX_PLAYER_ANIM_STOPS, playerStopState.peak,
        S.animEndsMissed, S.animPreexisting, #charConns))
    if S.animPreexistingCheck == false then
        add("      Проверка уже игравших анимаций при привязке недоступна (GetPlayingAnimationTracks).")
    end
    if S.animatorMissing then add("      Примечание: у персонажа хотя бы раз не найден Animator.") end
    add(string.format("[%s] Humanoid: bound=%s, HP=%d, STATE=%d, DEATH=%d",
        S.everHuman and "OK" or "--", tostring(S.everHuman), S.tags.HP or 0,
        S.tags.HSTATE or 0, S.tags.DEATH or 0))
    add(string.format("[%s] RootPart: found_ever=%s, source=%s, changes=%d, current=%s, missing_now=%s%s",
        S.rootFoundEver and "OK" or "--", tostring(S.rootFoundEver), clean(S.rootSource, 24),
        S.rootChanges, tostring(currentRoot ~= nil), tostring(S.rootMissing),
        S.rootLastAt and ("; last=T+" .. math.floor((S.rootLastAt - T0) * 1000) .. "ms") or ""))
    if not S.rootFoundEver then
        add("      RootPart не найден: движение и поиск объектов могли не работать.")
    end
    add(string.format("[%s] Tool: TOOL=%d", S.everTool and "OK" or "--", S.tags.TOOL or 0))
    add(string.format("[%s] Ввод: mode=%s, observers=%s, BTN_DOWN=%d, BTN_UP=%d, KEY=%d, вне кнопок=%d%s",
        (S.tags.BTN_DOWN or 0) > 0 and "OK" or (S.inputOK and caps.hitTest and "набл" or "--"),
        caps.inputMode, tostring(S.inputOK), S.tags.BTN_DOWN or 0, S.tags.BTN_UP or 0,
        S.tags.KEY_DOWN or 0, S.unmapped,
        (S.inputOK and not caps.hitTest) and "; hit-test недоступен, клавиатура может работать" or ""))
    add(string.format("[%s] Remote API: %s; %s",
        caps.remoteApi and "есть" or "НЕТ", tostring(caps.remoteApi), caps.remoteWhy))
    add(string.format("[%s] Remote hook: installed=%s, in_chain=%s, enabled=%s, state=%s",
        S.remoteHookInstalled and "уст." or "--", tostring(S.remoteHookInstalled),
        tostring(S.remoteHookInChain), tostring(S.remoteEnabled), S.remoteHookState))
    add(string.format("[%s] Remote calls: total=%d session=%d; first=%s; release=%s",
        S.remoteCalls > 0 and "OK" or "--", S.remoteCalls, S.remoteCallsSession,
        S.remoteFirstAt and ("T+" .. math.floor((S.remoteFirstAt - T0) * 1000) .. "ms") or "нет",
        S.remoteReleaseState ~= "" and S.remoteReleaseState or "не выполнялось"))
    if S.remoteCalls == 0 then
        add("      Вызовов не зафиксировано; это не доказывает, что hook или вызовы не работают.")
    end
    if S.remoteResidue then
        add("      Обнаружен остаток прошлого hook; новый hook не устанавливается до перезапуска экзекьютора.")
    end
    add(string.format("[%s] Lifecycle stubs: %d/%d; runtime restore в игре не проверялся",
        S.lifecycleOK and "OK" or "FAIL", S.lifecyclePassed or 0, S.lifecycleTotal or 0))
    add(string.format("[%s] Объекты рядом: tracked=%d/%d, binds player=%d npc=%d, watchers=%d folders=%d, scans=%d, conns=%d",
        S.everEnemy and "набл" or "--", #enemies, MAX_TRACKED, S.trackedPlayers, S.trackedNPCs,
        S.enemyWatchers, S.enemyFolders, S.enemyScanCount, trackConnCount))
    add(string.format(
        "      TRACK=%d, TANIM=%d, TANIMEND=%d, TDIST=%d, preexisting=%d, missed_end=%d; hostility не определяется",
        S.tags.TRACK or 0, S.tags.TANIM or 0, S.tags.TANIMEND or 0, S.tags.TDIST or 0,
        S.trackPreexisting, S.enemyEndsMissed))
    if S.enemyAnimatorMissing then
        add("      Примечание: у части отслеживаемых объектов не найден Animator.")
    end
    add(string.format("[%s] Атрибуты: observer=%s, ATTR=%d (строковые значения маскируются)",
        (S.tags.ATTR or 0) > 0 and "OK" or (S.attrOK and "набл" or "--"),
        tostring(S.attrOK), S.tags.ATTR or 0))
    add(string.format("[%s] Буфер: %s; setclipboard/toclipboard; test=%s%s",
        caps.clipboard and "есть" or "НЕТ",
        caps.clipboard and "обнаружен" or "нет",
        caps.clipboardOK == true and "успешно" or (caps.clipboardOK == false and "ошибка" or "не проверялся"),
        caps.clipboardOK == false and ("; " .. clean(caps.clipboardErr, 80)) or ""))
    add(string.format("[%s] Файл: %s; writefile; test=%s%s",
        caps.write and "есть" or "НЕТ",
        caps.write and "обнаружен" or "нет",
        caps.writeOK == true and "успешно" or (caps.writeOK == false and "ошибка" or "не проверялся"),
        caps.writeOK == false and ("; " .. clean(caps.writeErr, 80)) or ""))
    add("[OK] Интерфейс: " .. (caps.gethui and "gethui (скрытый)" or "PlayerGui (fallback)"))

    add("")
    add("=== Ограничения ===")
    add("- Это клиентское наблюдение; анимация/кнопка/remote не доказывают серверный удар, урон или уклонение.")
    add("- Отсутствие потери HP само по себе не считается успешным уклонением; классификации уклонения нет.")
    add("- Кнопки определяются только по попаданию в GuiButton; касание экрана вне кнопок кнопкой не считается.")
    add("- Кнопки, реализованные не через GuiButton, и произвольные жесты не распознаются.")
    add(string.format("- Объекты: до %d ближайших в радиусе %d; watcher-папок ≤ %d; обход ≤500 моделей/1200 инстансов.",
        MAX_TRACKED, RADIUS, TRACK_WATCH_LIMIT))
    add("- Вид объекта (player/npc) определяется по Players:GetPlayerFromCharacter; враждебность НЕ подтверждается.")
    add("- Объекты без Humanoid/Animator не отслеживаются или видны без анимаций; список неполный.")
    add("- Поиск: события появления + периодический fallback; min gap " ..
        math.floor(TRACK_SCAN_MIN_GAP * 1000) .. "ms, periodic " .. math.floor(TRACK_SCAN * 1000) .. "ms.")
    add("- Анимации, начавшиеся до привязки наблюдателя, могут быть показаны как preexisting только при доступном API.")
    add("  Отсутствие TANIM/ANIM не означает, что анимации не было.")
    add("- MOVE — эвристика по скорости персонажа, а не доказательство рывка или его успешности.")
    add("- Строковые аргументы: <string len=N id=Sx>; одинаковые строки получают один ID, разные — разные.")
    add("- Словарь строк ≤" .. STRING_ID_CAP .. ", хранимые значения ≤" .. STRING_STORE_LIMIT ..
        " байт; overflow/long — H-хэш, возможны коллизии; значения и таблица ID в отчёт не попадают.")
    add("- ID строк сбрасываются на каждой записи; ID объектов (R/B/TOOL/T) локальны для запуска и не стабильны между запусками.")
    add("- Raw remote-пути/имена, текст и имена кнопок, имена Tool/моделей и animation name не пишутся.")
    add("  Различение — по локальным ID и классу; attribute names остаются game-полями (чувствительные фильтруются).")
    add("- Имена игроков/чат/токены не пишутся; Instance-значения remote сводятся к классу без Name.")
    add("- Ошибки проходят маскирование Players.<player> и quoted-строк; нестандартные unquoted-пути могут остаться.")
    add("- Android/Delta: доступность hook, clipboard и writefile зависит от версии экзекьютора.")
    add("- Remote включён только пользователем; при остановке/выключении hook освобождается best-effort.")
    add("- Original chain берётся из результата hookmetamethod; rawget до установки — только аварийный fallback.")
    add("- Если снять hook безопасно нельзя, wrapper остаётся пассивным; runtime-восстановление не проверялось.")
    add("- RootPart ищется при привязке, по ChildAdded/Removed, RootPart/PrimaryPart signals и периодически 0.2с.")
    add("  Если RootPart не найден, движение и поиск объектов не работают; в отчёте это указано.")
    add("- Ограничения подписок на завершение анимаций: активные, а не суммарные; завершённые соединения удаляются.")
    add("- При смерти/респавне/остановке часть ANIMEND/TANIMEND может отсутствовать; начала сохраняются.")
    add("- Смена оружия ловится только для стандартных Tool; нестандартные системы могут не попасть.")
    add("- Журнал в памяти; закрытие UI/игры/экзекьютора или повторный запуск скрипта его стирает.")
    add("")

    if #S.errors > 0 then
        add("=== Ошибки компонентов ===")
        for _, text in ipairs(S.errors) do add("- " .. text) end
        add("")
    end

    add("=== Счётчики ===")
    local tags = {}
    for tag, count in pairs(S.tags) do tags[#tags + 1] = tag .. "=" .. count end
    table.sort(tags)
    add(#tags > 0 and table.concat(tags, " ") or "(нет)")
    add("")
    add("=== События ===")
    if S.dropped > 0 then
        add(string.format("--- ВНИМАНИЕ: %d старых строк вытеснено лимитом журнала ---", S.dropped))
    end
    if S.count == 0 then
        add("(журнал пуст)")
    else
        local startIndex = ((S.wi - S.count - 1) % CAP) + 1
        for offset = 0, S.count - 1 do
            add(S.buf[((startIndex - 1 + offset) % CAP) + 1] or "")
        end
    end
    add("=== Конец отчёта ===")
    return table.concat(out, "\n")
end

local function countLines(text)
    local count = 1
    for _ in text:gmatch("\n") do count = count + 1 end
    return count
end

-- Build viewer UI after report functions exist (callbacks use them)
do
    viewer = mk("Frame", {
        Name = "ReportViewer", AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.94, 0.90),
        BackgroundColor3 = BG, BorderSizePixel = 0, Visible = false, Active = true,
        ClipsDescendants = true, ZIndex = 50,
    }, root)
    corner(viewer, 12); stroke(viewer, LINE, 1)

    local vTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = PANEL,
        BorderSizePixel = 0, Text = "  Отчёт (снимок журнала)", TextColor3 = TEXT, TextSize = 16,
        Font = Enum.Font.SourceSansBold, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 51,
    }, viewer)
    local vp = Instance.new("UIPadding"); vp.PaddingLeft = UDim.new(0, 10); vp.Parent = vTitle

    viewerScroll = mk("ScrollingFrame", {
        Position = UDim2.fromOffset(10, 48), Size = UDim2.new(1, -20, 1, -182),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, ScrollBarThickness = 8,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y, ZIndex = 51,
    }, viewer)
    corner(viewerScroll, 8)

    viewerTextLabel = mk("TextLabel", {
        Position = UDim2.fromOffset(6, 6), Size = UDim2.new(1, -12, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Text = "",
        TextColor3 = TEXT, TextSize = 13, Font = Enum.Font.SourceSans,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, ZIndex = 51,
    }, viewerScroll)

    viewerInfo = mk("TextLabel", {
        Position = UDim2.new(0, 10, 1, -130), Size = UDim2.new(1, -20, 0, 28),
        BackgroundTransparency = 1, Text = "", TextColor3 = MUTED, TextSize = 11,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 51,
    }, viewer)

    viewerPrev = mk("TextButton", {
        Position = UDim2.new(0, 10, 1, -98), Size = UDim2.fromOffset(48, 36),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "<", TextColor3 = TEXT,
        TextSize = 20, Font = Enum.Font.SourceSansBold, ZIndex = 51,
    }, viewer)
    corner(viewerPrev, 8)
    viewerNext = mk("TextButton", {
        Position = UDim2.new(1, -58, 1, -98), Size = UDim2.fromOffset(48, 36),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = ">", TextColor3 = TEXT,
        TextSize = 20, Font = Enum.Font.SourceSansBold, ZIndex = 51,
    }, viewer)
    corner(viewerNext, 8)
    viewerPageLabel = mk("TextLabel", {
        Position = UDim2.new(0, 66, 1, -98), Size = UDim2.new(1, -132, 0, 36),
        BackgroundTransparency = 1, Text = "Стр. 1 / 1", TextColor3 = MUTED, TextSize = 12,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center, ZIndex = 51,
    }, viewer)

    local actionCount = caps.write and 3 or 2
    local function action(index, text, color)
        local cell = 1 / actionCount
        local b = mk("TextButton", {
            Position = UDim2.new(cell * (index - 1), 8, 1, -44),
            Size = UDim2.new(cell, -16, 0, 32), BackgroundColor3 = color,
            BorderSizePixel = 0, Text = text, TextColor3 = TEXT, TextSize = 13,
            Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 51,
        }, viewer)
        corner(b, 8)
        return b
    end
    local vCopy = action(1, "Копировать", BLUE)
    local vSave = caps.write and action(2, "В файл", PANEL2) or nil
    local vClose = action(actionCount, "Закрыть", DARKRED)

    uiConn(viewerPrev.Activated:Connect(guard("v-prev", function() showPage(viewerPage - 1) end)))
    uiConn(viewerNext.Activated:Connect(guard("v-next", function() showPage(viewerPage + 1) end)))
    uiConn(vCopy.Activated:Connect(guard("v-copy", function()
        local text = viewerText or ""
        local ok, err = tryCopy(text)
        if ok then
            viewerInfo.Text = string.format("Скопировано: %d строк, %d КБ", countLines(text),
                math.max(1, math.floor(#text / 1024)))
        else
            local file, saveErr = trySave(text)
            viewerInfo.Text = file and ("Буфер недоступен (" .. clean(err, 70) .. "). Файл: " .. file)
                or ("Буфер и файл недоступны (" .. clean(err, 60) .. "; " .. clean(saveErr, 60) .. ")")
        end
    end)))
    if vSave then
        uiConn(vSave.Activated:Connect(guard("v-save", function()
            local file, err = trySave(viewerText or "")
            viewerInfo.Text = file and ("Сохранено: " .. file) or ("Не сохранено: " .. clean(err, 160))
        end)))
    end
    uiConn(vClose.Activated:Connect(guard("v-close", closeViewer)))
end
uiRects[#uiRects + 1] = viewer

local function notify(text, bad)
    S.notify, S.notifyAt, S.notifyBad = redactText(text, 240), os.clock() + 3.5, bad == true
end

-- Start / stop / report actions
local function disconnectObservers()
    disconnectList(obsConns)
    clearChar()
    clearEnemies(true)
    touchSessions, keySessions = {}, {}
    S.enemyScanWantedAt = nil
end

local function refreshButtons()
    bStart.Active = not S.rec
    bStop.Active = S.rec
    bStart.BackgroundTransparency = S.rec and 0.45 or 0
    bStop.BackgroundTransparency = S.rec and 0 or 0.45
end

local function remoteShortState()
    if not S.remoteApi then return "API" end
    if S.remoteHookState:find("passive", 1, true) then return "pass" end
    if S.remoteHookState:find("blocked", 1, true)
        or S.remoteHookState:find("install error", 1, true) then
        return "ERR"
    end
    if not S.remoteEnabled then
        return S.remoteHookInChain and "pass" or "off"
    end
    if not S.rec then return "ready" end
    if S.remoteCallsSession > 0 then return "rec" end
    if S.remoteHookState:find("unverified", 1, true) then return "pass" end
    if S.remoteHookInstalled then return "on" end
    return "arm"
end

local function updateRemoteButton()
    if not remoteButton then return end
    local state = remoteShortState()
    remoteButton.Text = "R:" .. state
    if state == "rec" then
        remoteButton.BackgroundColor3 = GREEN
    elseif state == "on" or state == "arm" or state == "ready" then
        remoteButton.BackgroundColor3 = BLUE
    elseif state == "ERR" or state == "pass" then
        remoteButton.BackgroundColor3 = DARKRED
    else
        remoteButton.BackgroundColor3 = GRAY
    end
end

local function toggleRemote()
    if S.closed then return end
    if S.remoteEnabled then
        S.remoteEnabled = false
        local released, err = releaseRemoteHook("выключено пользователем")
        updateRemoteButton()
        if released then
            notify("Remote-диагностика выключена. Hook освобождён: " .. S.remoteReleaseState)
        else
            notify("Remote выключен, но hook пассивен: " .. tostring(err or S.remoteReleaseState), true)
        end
        return
    end
    if S.remoteResidue then
        updateRemoteButton()
        notify("Remote заблокирован: остаток прошлого hook. Перезапустите экзекьютор.", true)
        return
    end
    if not refreshRemoteApi() then
        updateRemoteButton()
        notify("Remote-диагностика недоступна: " .. caps.remoteWhy, true)
        return
    end
    S.remoteEnabled = true
    if S.rec then
        local okCall, ok, err = pcall(installRemoteHook)
        if not okCall or not ok then
            S.remoteEnabled = false
            updateRemoteButton()
            notify("Remote hook не установлен: " .. tostring(err or S.remoteHookState), true)
            return
        end
        notify("Remote-диагностика включена. Вызовов пока не зафиксировано.")
    else
        S.remoteHookState = "armed; hook будет установлен при старте записи"
        notify("Remote включён. Hook будет установлен при старте записи.")
    end
    updateRemoteButton()
end

local function setupSession()
    obsConn(player.CharacterAdded:Connect(guard("char-added", function(character)
        if S.rec then bindChar(character) end
    end)))
    obsConn(player.CharacterRemoving:Connect(guard("char-removing", function()
        if not S.rec then return end
        say("CHAR", "CharacterRemoving")
        clearChar()
        clearEnemies(true)
    end)))
    pcall(function() watchAttrs(player, "player", obsConns) end)
end

local api
local function closeDiagnostics()
    if S.closed then return end
    if S.rec then
        local segment = S.segs[#S.segs]
        if segment and not segment.stop then segment.stop = os.clock() end
        say("SYS", "=== REC STOP (close UI) ===")
        S.rec = false
        S.gen = S.gen + 1
        S.pending = false
        disconnectObservers()
    end
    S.remoteEnabled = false
    local released, releaseErr = releaseRemoteHook("close UI")
    if not released then
        local warning = "Close: remote hook не снят безопасно: " .. tostring(releaseErr or S.remoteReleaseState)
        pcall(recordError, "remote-release", warning)
        pcall(warn, "[GloryBound Diag] " .. warning)
    end
    S.closed = true
    pcall(disconnectObservers)
    pcall(disconnectList, uiConns)
    pcall(function() if root then root:Destroy() end end)
    if genv.__GloryBoundDiagnostic == api then genv.__GloryBoundDiagnostic = nil end
end

local function startRecording()
    if S.closed or S.rec then return end
    S.inputOK = false
    disconnectObservers()
    S.rec = true
    S.gen = S.gen + 1
    S.remoteCallsSession = 0
    S.remoteFirstSessionAt = nil
    resetStringIds()
    local generation = S.gen
    local startAt = os.clock()
    S.segs[#S.segs + 1] = { start = startAt }
    S.starts = S.starts + 1
    say("SYS", string.format("=== REC START #%d === journal=%d/%d", S.starts, S.count, CAP))
    refreshButtons()
    local ok1, err1 = pcall(setupSession); if not ok1 then recordError("session", err1) end
    local ok2, err2 = pcall(setupInput); if not ok2 then recordError("input", err2) end
    if S.remoteEnabled then
        local okCall, installOk, installErr = pcall(installRemoteHook)
        if not okCall or not installOk then
            S.remoteEnabled = false
            local reason = tostring(installErr or S.remoteHookState)
            recordError("remote-hook", reason)
            say("SYS", "remote отключён: " .. reason)
        end
    else
        say("SYS", "remote-диагностика выключена пользователем (по умолчанию off)")
    end
    updateRemoteButton()
    S.enemyWatchers = 0
    local okWatch, errWatch = pcall(setupEnemyWatchers, generation)
    if not okWatch then recordError("track-watchers", errWatch) end
    local ok3, err3 = pcall(enemyLoop, generation); if not ok3 then recordError("track-loop", err3) end
    local ok5, err5 = pcall(motionLoop, generation); if not ok5 then recordError("motion-loop", err5) end
    if player.Character then
        local ok4, err4 = pcall(bindChar, player.Character); if not ok4 then recordError("char-bind", err4) end
    else
        say("SYS", "персонаж отсутствует; ждём CharacterAdded")
    end
    notify("Запись начата. Можно свернуть окно.")
end

local function stopRecording()
    if not S.rec then notify("Запись уже остановлена.", true); return end
    local now = os.clock()
    local segment = S.segs[#S.segs]
    if segment and not segment.stop then segment.stop = now end
    say("SYS", string.format("=== REC STOP === segment=%s", clockText(segment and (now - segment.start) * 1000 or 0)))
    S.rec = false
    S.gen = S.gen + 1
    S.pending = false
    disconnectObservers()
    local released, releaseErr = releaseRemoteHook("recording stopped")
    updateRemoteButton()
    refreshButtons()
    if released then
        notify("Запись остановлена. Наблюдатели отключены. Remote: " .. S.remoteReleaseState)
    else
        notify("Запись остановлена. Remote hook не снят безопасно: " ..
            tostring(releaseErr or S.remoteReleaseState), true)
    end
end

local function clearJournal()
    S.buf, S.wi, S.count, S.total, S.dropped, S.firstDrop = {}, 1, 0, 0, 0, nil
    S.tags, S.skips, S.errors, S.errSeen, S.errCount, S.lastErrLog = {}, {}, {}, {}, 0, 0
    S.deaths, S.respawns, S.lastDeath, S.pending, S.unmapped, S.starts = 0, 0, nil, false, 0, 0
    S.remoteCalls, S.remoteFirstAt = 0, nil
    S.remoteCallsSession, S.remoteFirstSessionAt = 0, nil
    resetStringIds()
    S.animEndsMissed, S.enemyEndsMissed = 0, 0
    S.animPreexisting, S.trackPreexisting = 0, 0
    S.enemyScanCount, S.trackedPlayers, S.trackedNPCs = 0, 0, 0
    if playerStopState then playerStopState.missed = 0 end
    if S.remoteHookInstalled
        and not S.remoteHookState:find("passive", 1, true)
        and not S.remoteHookState:find("blocked", 1, true)
        and not S.remoteHookState:find("install error", 1, true)
        and not S.remoteHookState:find("unverified", 1, true) then
        S.remoteHookState = "installed; после очистки вызовов нет"
    end
    S.clears = S.clears + 1
    keyBuckets, globalBuckets = {}, {}
    touchSessions, keySessions = {}, {}
    S.segs = S.rec and { { start = os.clock() } } or {}
    say("SYS", "Журнал очищен пользователем; запись " .. (S.rec and "продолжается" or "остановлена"))
    notify("Журнал очищен.")
end

local clearArmed, closeArmed = 0, 0
local function doClear()
    local now = os.clock()
    if now < clearArmed then
        clearArmed = 0
        bClear.Text = "Очистить"
        clearJournal()
    else
        clearArmed = now + 3
        bClear.Text = "Точно очистить?"
        notify("Нажмите «Очистить» ещё раз в течение 3 секунд.", true)
        task.delay(3, function()
            if not S.closed and os.clock() >= clearArmed then bClear.Text = "Очистить" end
        end)
    end
end

local function doClose()
    local now = os.clock()
    if now < closeArmed then
        closeArmed = 0
        closeDiagnostics()
    else
        closeArmed = now + 3
        bClose.Text = "Точно закрыть?"
        notify("Закрытие сотрёт несохранённый журнал. Нажмите ещё раз.", true)
        task.delay(3, function()
            if not S.closed and os.clock() >= closeArmed then bClose.Text = "Закрыть" end
        end)
    end
end

local function copyReport()
    local text = buildReport()
    local ok, err = tryCopy(text)
    if ok then
        notify(string.format("Скопировано: %d строк, %d КБ", countLines(text),
            math.max(1, math.floor(#text / 1024))))
        return
    end
    local file, saveErr = trySave(text)
    local info = file and ("Буфер недоступен (" .. clean(err, 80) .. "). Файл: " .. file)
        or ("Буфер и файл недоступны (" .. clean(err, 60) .. "; " .. clean(saveErr, 60) .. ")")
    openViewer(text, info)
end

local function showReport()
    openViewer(buildReport(), S.rec and "Снимок; запись продолжается." or "Снимок; запись остановлена.")
end

-- wire main buttons
uiConn(bStart.Activated:Connect(guard("start", function() if not S.rec then startRecording() end end)))
uiConn(bStop.Activated:Connect(guard("stop", function() if S.rec then stopRecording() end end)))
uiConn(bCopy.Activated:Connect(guard("copy", copyReport)))
uiConn(bShow.Activated:Connect(guard("show", showReport)))
uiConn(bClear.Activated:Connect(guard("clear", doClear)))
uiConn(bClose.Activated:Connect(guard("close", doClose)))
uiConn(remoteButton.Activated:Connect(guard("remote-toggle", toggleRemote)))

-- No hook is installed at load. Remote diagnostics are opt-in and default off.
refreshRemoteApi()
updateRemoteButton()
say("SYS", string.format("GloryBound diagnostic v%s loaded; placeId=%s", VERSION, PLACE_ID))
say("SYS", string.format("caps: touch=%s key=%s hit=%s gethui=%s remoteApi=%s clip=%s file=%s",
    tostring(caps.touch), tostring(caps.keyboard), tostring(caps.hitTest), tostring(caps.gethui),
    tostring(caps.remoteApi), tostring(caps.clipboard), tostring(caps.write)))
say("SYS", "remote diagnostics: default=off; toggle R in the title bar")
if not caps.remoteApi then say("SYS", "remote API недоступен: " .. caps.remoteWhy) end

api = { __gbdiag = true, Version = VERSION, Close = closeDiagnostics }
genv.__GloryBoundDiagnostic = api

local function updateStatus()
    if S.closed then return end
    local now = os.clock()
    for input, session in pairs(touchSessions) do
        if now - session.start > 60 then touchSessions[input] = nil end
    end
    for input, session in pairs(keySessions) do
        if now - session.start > 60 then keySessions[input] = nil end
    end
    if S.notify and now < S.notifyAt then
        status.Text = (S.notifyBad and "! " or "> ") .. S.notify
        status.TextColor3 = S.notifyBad and Color3.fromRGB(255, 150, 150) or TEXT
    else
        local totalMs = 0
        for _, segment in ipairs(S.segs) do
            local stopAt = segment.stop or (S.rec and now) or nil
            if stopAt then totalMs = totalMs + (stopAt - segment.start) * 1000 end
        end
        local death = S.deaths > 0 and (" · смертей " .. S.deaths) or ""
        if S.rec then
            status.Text = string.format("● ЗАПИСЬ %s · событий %d/%d\nпропущено %d · ошибок %d%s",
                clockText(totalMs), S.count, CAP, skipTotal(), S.errCount, death)
            status.TextColor3 = Color3.fromRGB(155, 235, 170)
        else
            status.Text = string.format("■ ОСТАНОВЛЕНО · событий %d/%d\nпропущено %d · ошибок %d%s",
                S.count, CAP, skipTotal(), S.errCount, death)
            status.TextColor3 = MUTED
        end
    end
    local animState = (S.tags.ANIM or 0) > 0 and "OK" or (S.everAnim and "набл" or "--")
    local inputState
    if (S.tags.BTN_DOWN or 0) > 0 then
        inputState = "OK"
    elseif S.inputOK and caps.hitTest then
        inputState = "набл"
    elseif S.inputOK then
        inputState = "LIM"
    else
        inputState = "--"
    end
    local clipState
    if not caps.clipboard then clipState = "NET"
    elseif caps.clipboardOK == false then clipState = "ERR"
    elseif caps.clipboardOK == true then clipState = "OK"
    else clipState = "есть" end
    local trackState = (S.enemyWatchers > 0 or #enemies > 0) and (#enemies .. "/" .. MAX_TRACKED) or "--"
    capsLabel.Text = string.format("Аним:%s Ввод:%s R:%s Об:%s Б:%s",
        animState, inputState, remoteShortState(), trackState, clipState)
    updateRemoteButton()
    mini.Text = S.rec and "● REC" or "DIAG"
    mini.BackgroundColor3 = S.rec and Color3.fromRGB(130, 42, 42) or BLUE
    bStart.Active, bStop.Active = not S.rec, S.rec
end

task.spawn(function()
    while not S.closed do
        pcall(updateStatus)
        task.wait(0.5)
    end
end)

refreshButtons()
updateStatus()
notify("Диагностика готова. Нажмите «Начать запись».")
