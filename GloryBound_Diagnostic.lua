-- GloryBound diagnostic (read-only). Version 1.9
-- Delta Executor / Android. No game actions, no HTTP, no loadstring.
-- Journal is in memory only; death/respawn preserves it, closing the UI does not.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local VERSION = "1.11"
local notify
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
local CLIP_SAFE_LIMIT = 32768
local REPORT_PAGE_LINES = 40
local TEST_DEFAULT_HEIGHT = 6
local TEST_HEIGHT_MAX = 50
local POSITION_MOVE_LIMIT = 90
local POSITION_TARGET_SLOP = 5
local POSITION_ROOT_SLOP = 5
local ASSIGN_TIMEOUT = 10
local POSITION_PREVIEW_TIMEOUT = 15
local SPIN_CAL_TIMEOUT = 10
local SPIN_MIN_HOLD = 10
local SPIN_MAX_HOLD = 3000
local HOLD_CHANGE_STEP = 0.05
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
    targetModel = nil, targetLabel = "", targetKind = "",
    test = {
        active = false, mode = "none", targetModel = nil, targetLabel = "", targetKind = "",
        startAt = nil, startHP = nil, startDist = nil, startDist3D = nil,
        startDeaths = 0, startRoot = nil,
        firstHpAt = nil, firstHpValue = nil, firstHpFrom = nil, firstHpDelta = nil,
        hpDrops = 0, lastHpAt = nil, lastHpDelta = nil, lastHP = nil, endAt = nil,
        endHP = nil, endDist = nil, endDist3D = nil, reason = "", startTags = {}, lastSummary = nil,
    },
    positionTest = {
        active = false, height = TEST_DEFAULT_HEIGHT, targetModel = nil, targetLabel = "",
        startAt = nil, startDist = nil, startDist3D = nil, startDY = nil,
        startDeaths = 0, startRoot = nil, endDist3D = nil, lastSummary = nil,
    },
    features = { normal = false, spin = false, blessing = false, hold = false },
    testUI = {},
    lastButton = nil, attackButton = nil, inputBackend = nil, inputBackendWhy = "",
    inputBackends = {}, inputBackendOrder = {}, inputBackendName = nil,
    assignMode = false, assignUntil = nil, inputLock = nil, positionPreview = nil,
    tapMs = 80, spinHoldMs = 700, spinCalibratedMs = nil, spinCalibratedFor = nil,
    spinCalibrationResult = "не калибровалось", spinCalibrationError = false,
    calibration = nil, spinPoint = nil, lastSpinPlanned = nil, lastSpinActual = nil, lastSpinStage = nil,
    lastSpinResult = nil, lastNormalResult = nil,
    manualProbe = nil, autoProbe = nil, lastManualProbe = nil, lastAutoProbe = nil,
    buttonProbeConns = {}, buttonProbeId = nil,
    spinBackend = nil, spinBackendName = "none", spinBackendWhy = "",
    action = nil, positionAction = nil,
    poly = nil, polyResult = "Полигон: тест не запускался.",
    clipboardLargeSkips = 0,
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
    inputInjection = "none", inputDetected = "",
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

-- Input injection is detected, never used at load. The actual single-action
-- test must be pressed explicitly after calibrating a button.
do
    local function apiCall(method, stage, ...)
        local ok, result, err = pcall(method, ...)
        if not ok then return nil, tostring(result), stage end
        if result == false then return nil, tostring(err or "explicit false"), stage end
        if result == nil and err ~= nil then return nil, tostring(err), stage end
        if result == true and err == false then return nil, "nested explicit false", stage end
        return true
    end

    local vim
    local okService, service = pcall(function() return game:GetService("VirtualInputManager") end)
    if okService and service then vim = service end
    local hasVimButton = false
    local hasVimTouch = false
    if vim then
        local okButton, value = pcall(function() return type(vim.SendMouseButtonEvent) == "function" end)
        hasVimButton = okButton and value == true
        local okTouch, valueTouch = pcall(function() return type(vim.SendTouchEvent) == "function" end)
        hasVimTouch = okTouch and valueTouch == true
    end
    local hasAbs = type(mousemoveabs) == "function"
    local hasClick = type(mouse1click) == "function"
    local hasHold = type(mouse1press) == "function" and type(mouse1release) == "function"
    local order, backends = {}, {}
    local layerCollector = playerGui -- Instance: PlayerGui is a LayerCollector for game UI
    local touchId = 1
    local beginState = (Enum.UserInputState.Begin and Enum.UserInputState.Begin.Value) or 0
    local changeState = (Enum.UserInputState.Change and Enum.UserInputState.Change.Value) or 1
    local endState = (Enum.UserInputState.End and Enum.UserInputState.End.Value) or 2

    if hasVimButton then
        local function vimMove(x, y)
            if type(vim.SendMouseMoveEvent) ~= "function" then return true end
            return apiCall(vim.SendMouseMoveEvent, "move", vim, x, y, layerCollector)
        end
        local function vimDown(x, y)
            local moved, moveErr = vimMove(x, y)
            if not moved then return nil, moveErr, "move" end
            return apiCall(vim.SendMouseButtonEvent, "down", vim, x, y, 0, true, layerCollector, 0)
        end
        local function vimUp(x, y)
            return apiCall(vim.SendMouseButtonEvent, "up", vim, x, y, 0, false, layerCollector, 0)
        end
        backends["VIM-mouse"] = {
            name = "VIM-mouse", hold = true, holdKind = "mouse",
            down = vimDown, up = vimUp,
            click = function(x, y)
                local ok, err, stage = vimDown(x, y)
                if not ok then return nil, err, stage end
                task.wait(0.03)
                return vimUp(x, y)
            end,
        }
        order[#order + 1] = "VIM-mouse"
    end

    if hasVimTouch then
        local touchActive = false
        local function touchDown(x, y)
            local ok, err, stage = apiCall(vim.SendTouchEvent, "down", vim, touchId, beginState, x, y)
            if ok then touchActive = true end
            return ok, err, stage
        end
        local function touchChange(x, y)
            if not touchActive then return true end
            return apiCall(vim.SendTouchEvent, "change", vim, touchId, changeState, x, y)
        end
        local function touchUp(x, y)
            touchActive = false
            return apiCall(vim.SendTouchEvent, "up", vim, touchId, endState, x, y)
        end
        backends["VIM-touch"] = {
            name = "VIM-touch", hold = true, holdKind = "touch",
            down = touchDown, up = touchUp, change = touchChange,
            click = function(x, y)
                local ok, err, stage = touchDown(x, y)
                if not ok then return nil, err, stage end
                task.wait(0.03)
                return touchUp(x, y)
            end,
        }
        order[#order + 1] = "VIM-touch"
    end

    if hasAbs and (hasClick or hasHold) then
        local function move(x, y)
            return apiCall(mousemoveabs, "move", x, y)
        end
        local function mouseDown(x, y)
            local moved, moveErr = move(x, y)
            if not moved then return nil, "mousemoveabs: " .. tostring(moveErr), "move" end
            if hasHold then return apiCall(mouse1press, "down") end
            if hasClick then return apiCall(mouse1click, "click") end
            return nil, "mouse press не найден", "down"
        end
        local function mouseUp()
            if hasHold then return apiCall(mouse1release, "up") end
            return true
        end
        backends["mouse-abs"] = {
            name = "mouse-abs", hold = hasHold, holdKind = "mouse",
            down = mouseDown, up = mouseUp,
            click = function(x, y)
                local moved, moveErr = move(x, y)
                if not moved then return nil, "mousemoveabs: " .. tostring(moveErr), "move" end
                if hasClick then return apiCall(mouse1click, "click") end
                local ok, err, stage = mouseDown(x, y)
                if not ok then return nil, err, stage end
                task.wait(0.03)
                return mouseUp()
            end,
        }
        order[#order + 1] = "mouse-abs"
    end

    S.inputBackends, S.inputBackendOrder = backends, order
    local preferred = nil
    if UIS.TouchEnabled and not UIS.MouseEnabled and backends["VIM-touch"] then
        preferred = "VIM-touch"
    elseif backends["VIM-mouse"] then
        preferred = "VIM-mouse"
    elseif backends["VIM-touch"] then
        preferred = "VIM-touch"
    elseif backends["mouse-abs"] then
        preferred = "mouse-abs"
    end
    S.inputBackend = preferred and backends[preferred] or nil
    S.inputBackendName = preferred
    if not preferred then
        S.inputBackendWhy = "VIM mouse/VIM touch/mouse-abs не найдены"
    end
    caps.inputInjection = preferred or "none"
    caps.inputDetected = table.concat(order, ",")
    S.spinBackend = backends["VIM-touch"]
    S.spinBackendName = S.spinBackend and "VIM-touch" or "none"
    S.spinBackendWhy = S.spinBackend and "touch Begin/Change/End"
        or "VIM-touch недоступен: Spin hold не отправляется"
end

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
local PURPLE = Color3.fromRGB(92, 64, 132)
local GRAY = Color3.fromRGB(58, 64, 76)
local DARKRED = Color3.fromRGB(92, 38, 38)

local U = {}
local root
do
local viewport = (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize) or Vector2.new(800, 450)
local panelW = math.clamp(math.floor(viewport.X * 0.46), 286, 356)
if viewport.X < panelW + 16 then panelW = math.max(240, math.floor(viewport.X) - 16) end
local panelH = 264
local startX = math.max(8, math.floor((viewport.X - panelW) / 2))
local startY = math.max(8, math.min(52, math.floor(viewport.Y) - panelH - 8))

root = mk("ScreenGui", {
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

U.main = mk("Frame", {
    Name = "Main", Position = UDim2.fromOffset(startX, startY), Size = UDim2.fromOffset(panelW, panelH),
    BackgroundColor3 = BG, BackgroundTransparency = 0.03, BorderSizePixel = 0,
    ClipsDescendants = true, Active = true,
}, root)
corner(U.main, 12); stroke(U.main, LINE, 1)

U.title = mk("TextButton", {
    Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 36),
    BackgroundColor3 = PANEL, AutoButtonColor = false, BorderSizePixel = 0,
    Text = "  GB", TextColor3 = TEXT, TextSize = 16,
    Font = Enum.Font.SourceSansBold, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 2,
}, U.main)
do
    local p = Instance.new("UIPadding"); p.PaddingLeft = UDim.new(0, 10); p.Parent = U.title
end

U.status = mk("TextLabel", {
    Position = UDim2.fromOffset(10, 40), Size = UDim2.new(1, -20, 0, 40),
    BackgroundTransparency = 1, Text = "Готово.", TextColor3 = MUTED, TextSize = 12,
    Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 2,
}, U.main)

U.capsLabel = mk("TextLabel", {
    Position = UDim2.fromOffset(10, 84), Size = UDim2.new(1, -20, 0, 26),
    BackgroundTransparency = 1, Text = "", TextColor3 = Color3.fromRGB(130, 142, 160),
    TextSize = 10, Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 2,
}, U.main)

U.polyButton = mk("TextButton", {
    Position = UDim2.new(1, -198, 0, 3), Size = UDim2.fromOffset(32, 30),
    BackgroundColor3 = GREEN, BorderSizePixel = 0, Text = "P", TextColor3 = TEXT,
    TextSize = 14, Font = Enum.Font.SourceSansBold, ZIndex = 3,
}, U.main)
corner(U.polyButton, 7)

U.testButton = mk("TextButton", {
    Position = UDim2.new(1, -160, 0, 3), Size = UDim2.fromOffset(32, 30),
    BackgroundColor3 = PANEL2, BorderSizePixel = 0, Text = "T", TextColor3 = TEXT,
    TextSize = 14, Font = Enum.Font.SourceSansBold, ZIndex = 3,
}, U.main)
corner(U.testButton, 7)

U.remoteButton = mk("TextButton", {
    Position = UDim2.new(1, -122, 0, 3), Size = UDim2.fromOffset(74, 30),
    BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "R:off", TextColor3 = TEXT,
    TextSize = 11, Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 3,
}, U.main)
corner(U.remoteButton, 7)

U.collapse = mk("TextButton", {
    Position = UDim2.new(1, -42, 0, 3), Size = UDim2.fromOffset(38, 30),
    BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "-", TextColor3 = TEXT,
    TextSize = 22, Font = Enum.Font.SourceSansBold, ZIndex = 3,
}, U.main)
corner(U.collapse, 7)

local pad, gap, bH = 10, 8, 44
local bW = math.floor((panelW - pad * 2 - gap) / 2)
local y1, y2, y3 = 114, 164, 214
local function button(text, x, y, color)
    local b = mk("TextButton", {
        Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(bW, bH),
        BackgroundColor3 = color, BorderSizePixel = 0, Text = text, TextColor3 = Color3.new(1, 1, 1),
        TextSize = 15, Font = Enum.Font.SourceSansBold, TextWrapped = true, AutoButtonColor = true, ZIndex = 3,
    }, U.main)
    corner(b, 8)
    return b
end

U.bStart = button("Начать запись", pad, y1, GREEN)
U.bStop = button("Остановить запись", pad + bW + gap, y1, RED)
U.bCopy = button("Копировать отчёт", pad, y2, BLUE)
U.bShow = button("Показать отчёт", pad + bW + gap, y2, PANEL2)
U.bClear = button("Очистить", pad, y3, GRAY)
U.bClose = button("Закрыть", pad + bW + gap, y3, DARKRED)

U.mini = mk("TextButton", {
    Name = "Mini", Position = UDim2.fromOffset(startX, startY), Size = UDim2.fromOffset(88, 54),
    BackgroundColor3 = BLUE, BorderSizePixel = 0, Text = "DIAG", TextColor3 = Color3.new(1, 1, 1),
    TextSize = 14, Font = Enum.Font.SourceSansBold, TextWrapped = true,
    AutoButtonColor = true, Visible = false, ZIndex = 20,
}, root)
corner(U.mini, 12); stroke(U.mini, LINE, 1)

U.rects = { U.main, U.mini }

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

U.draggable = draggable
draggable(U.main, U.title)
draggable(U.mini, U.mini, function()
    if (S.test.active or S.positionTest.active or S.action or S.positionAction or S.poly
        or S.calibration or S.inputLock or S.positionPreview or S.assignMode)
        and type(S.stopAllTests) == "function" then
        S.stopAllTests("mini STOP")
        return
    end
    U.mini.Visible = false
    U.main.Position = U.mini.Position
    U.main.Visible = true
    clampFrame(U.main)
end)

do
    local cam = Workspace.CurrentCamera
    if cam then
        uiConn(cam:GetPropertyChangedSignal("ViewportSize"):Connect(guard("viewport", function()
            if not S.closed then clampFrame(U.main); clampFrame(U.mini) end
        end)))
    end
end

local function setCollapsed(value)
    if S.closed then return end
    if value then
        U.mini.Position = U.main.Position
        U.mini.Visible = true
        U.main.Visible = false
        clampFrame(U.mini)
    else
        U.main.Position = U.mini.Position
        U.mini.Visible = false
        U.main.Visible = true
        clampFrame(U.main)
    end
end
U.setCollapsed = setCollapsed

uiConn(U.collapse.Activated:Connect(guard("collapse", function() U.setCollapsed(true) end)))
uiConn(root.AncestryChanged:Connect(guard("ui-parent", function()
    if S.closed or root.Parent then return end
    task.delay(0.5, function()
        if S.closed or root.Parent then return end
        if not pcall(function() root.Parent = container end) then
            pcall(function() root.Parent = playerGui end)
        end
    end)
end)))
end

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
    for _, frame in ipairs(U.rects) do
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

-- Event probes: what the assigned GuiButton actually receives for a manual
-- touch and for a synthetic hold. They do not alter or block game input.
local function newProbe(kind)
    return {
        kind = kind, start = os.clock(), done = false, counts = {}, order = {},
        attrs = {}, reason = nil,
    }
end

local function probeTarget()
    if S.autoProbe and not S.autoProbe.done then return S.autoProbe end
    if S.manualProbe and not S.manualProbe.done then return S.manualProbe end
    return nil
end

local function finishProbe(probe, reason)
    if not probe or probe.done then return end
    probe.done = true
    probe.endAt = os.clock()
    probe.reason = reason or "done"
    if probe.kind == "manual" then
        S.lastManualProbe = probe
        if S.manualProbe == probe then S.manualProbe = nil end
    else
        S.lastAutoProbe = probe
        if S.autoProbe == probe then S.autoProbe = nil end
    end
end

local function recordProbeEvent(event, input, gameProcessed, x, y, clickCount)
    local probe = probeTarget()
    if not probe then return end
    local at = os.clock()
    probe.counts[event] = (probe.counts[event] or 0) + 1
    local inputType, inputState, position = "nil", "nil", nil
    if input then
        pcall(function() inputType = tostring(input.UserInputType) end)
        pcall(function() inputState = tostring(input.UserInputState) end)
        pcall(function() position = input.Position end)
    end
    if #probe.order < 20 then
        probe.order[#probe.order + 1] = string.format("%s+%d", event,
            math.floor((at - probe.start) * 1000 + 0.5))
    end
    local posText = "?"
    if typeof(position) == "Vector2" then
        posText = string.format("%.0f,%.0f", position.X, position.Y)
    elseif type(x) == "number" and type(y) == "number" then
        posText = string.format("%.0f,%.0f", x, y)
    end
    say("BTNEVT", string.format(
        "%s %s +%dms type=%s state=%s pos=%s gp=%s click=%s",
        probe.kind, event, math.floor((at - probe.start) * 1000 + 0.5),
        inputType, inputState, posText, tostring(gameProcessed), tostring(clickCount or "—")))
end

local function recordProbeAttr(name, value)
    local lower = string.lower(tostring(name or ""))
    local interesting = lower == "bag_chargeat" or lower == "move"
        or lower == "moveduration" or lower:find("charge", 1, true) ~= nil
    if not interesting then return end
    local probe = probeTarget()
    if not probe then return end
    local entry = probe.attrs[name]
    if not entry then
        entry = { count = 0, firstAt = os.clock(), last = nil }
        probe.attrs[name] = entry
    end
    entry.count = entry.count + 1
    entry.last = value
    entry.lastAt = os.clock()
    say("PROBEATTR", string.format("%s %s=%s", probe.kind, clean(name, 30), fmtVal(value, 0)))
end

local function detachButtonProbe()
    disconnectList(S.buttonProbeConns or {})
    S.buttonProbeConns = {}
    S.buttonProbeId = nil
end

local function attachButtonProbe(button)
    detachButtonProbe()
    if not button then return end
    S.buttonProbeId = safeObjectId(button, "B")
    local function add(eventName, callback)
        local ok, connection = pcall(function()
            return button[eventName]:Connect(guard("button-probe", callback))
        end)
        if ok and connection then S.buttonProbeConns[#S.buttonProbeConns + 1] = connection end
    end
    add("InputBegan", function(input, gameProcessed)
        recordProbeEvent("InputBegan", input, gameProcessed, nil, nil, nil)
    end)
    add("InputEnded", function(input, gameProcessed)
        recordProbeEvent("InputEnded", input, gameProcessed, nil, nil, nil)
    end)
    add("InputChanged", function(input, gameProcessed)
        recordProbeEvent("InputChanged", input, gameProcessed, nil, nil, nil)
    end)
    add("MouseButton1Down", function(x, y)
        recordProbeEvent("MouseButton1Down", nil, nil, x, y, nil)
    end)
    add("MouseButton1Up", function(x, y)
        recordProbeEvent("MouseButton1Up", nil, nil, x, y, nil)
    end)
    add("MouseButton1Click", function()
        recordProbeEvent("MouseButton1Click", nil, nil, nil, nil, nil)
    end)
    add("Activated", function(input, clickCount)
        recordProbeEvent("Activated", input, nil, nil, nil, clickCount)
    end)
end

S.probeCount = function(probe, event)
    return probe and probe.counts and probe.counts[event] or 0
end

S.probeAttrCount = function(probe, wanted)
    if not probe or not probe.attrs then return 0 end
    local lower = string.lower(wanted)
    for name, entry in pairs(probe.attrs) do
        if string.lower(tostring(name)) == lower then return entry.count or 0 end
    end
    return 0
end

S.probeBrief = function(probe)
    if not probe then return "—" end
    local c = probe.counts or {}
    return string.format("IB%d IE%d M%d/%d A%d Chg%d Mov%d",
        c.InputBegan or 0, c.InputEnded or 0,
        c.MouseButton1Down or 0, c.MouseButton1Up or 0,
        c.Activated or 0, S.probeAttrCount(probe, "BAG_ChargeAt"),
        S.probeAttrCount(probe, "Move") + S.probeAttrCount(probe, "MoveDuration"))
end

S.newProbe = newProbe
S.finishProbe = finishProbe
S.recordProbeAttr = recordProbeAttr
S.attachButtonProbe = attachButtonProbe
S.detachButtonProbe = detachButtonProbe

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
                local viewport = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or nil
                local insetX, insetY = guiInset()
                S.lastButton = { id = buttonId, class = className, button = button,
                    x = input.Position.X, y = input.Position.Y, at = os.clock(),
                    viewportX = viewport and math.floor(viewport.X) or 0,
                    viewportY = viewport and math.floor(viewport.Y) or 0,
                    insetX = insetX, insetY = insetY }
                if S.assignMode then
                    local previousId = S.attackButton and S.attackButton.id or nil
                    S.attackButton = {
                        id = buttonId, class = className, x = input.Position.X, y = input.Position.Y,
                        at = os.clock(), button = button,
                        viewportX = viewport and math.floor(viewport.X) or 0,
                        viewportY = viewport and math.floor(viewport.Y) or 0,
                        insetX = insetX, insetY = insetY,
                    }
                    S.assignMode, S.assignUntil = false, nil
                    S.spinPoint = nil
                    if previousId ~= buttonId and S.spinCalibratedFor then
                        S.spinCalibratedMs, S.spinCalibratedFor = nil, nil
                        S.spinHoldMs = 700
                        S.spinCalibrationResult = "кнопка изменена: калибровка Spin требуется заново"
                        S.spinCalibrationError = true
                        say("CAL", "spin_calibration_invalidated button_changed old=" ..
                            tostring(previousId) .. " new=" .. buttonId)
                    end
                    say("CAL", string.format(
                        "assigned id=%s class=%s x=%.0f y=%.0f viewport=%dx%d; role=manual; not_proven",
                        buttonId, className, input.Position.X, input.Position.Y,
                        viewport and math.floor(viewport.X) or 0,
                        viewport and math.floor(viewport.Y) or 0
                    ))
                    notify("Кнопка " .. buttonId .. " назначена вручную. Это не доказательство атаки.")
                    if S.attachButtonProbe then S.attachButtonProbe(button) end
                    S.manualProbe, S.autoProbe, S.lastManualProbe, S.lastAutoProbe = nil, nil, nil, nil
                    S.spinPoint = nil
                end
                local session = { id = buttonId, class = className, start = os.clock(), logged = false,
                    kind = kind == Enum.UserInputType.Touch and "touch" or "click" }
                touchSessions[input] = session
                if S.calibration and S.calibration.active and S.calibration.buttonId == buttonId then
                    S.calibration.downAt = os.clock()
                    S.calibration.input = input
                    S.spinPoint = { x = input.Position.X, y = input.Position.Y }
                    S.spinCalibrationResult = "ожидание отпускания " .. buttonId
                    say("CAL", "spin_down " .. buttonId)
                end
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
            if S.calibration and S.calibration.active and S.calibration.input == input
                and S.calibration.downAt then
                local held = math.floor((os.clock() - S.calibration.downAt) * 1000 + 0.5)
                S.spinCalibratedMs = held
                S.spinCalibratedFor = session.id
                S.spinHoldMs = math.clamp(held, 10, 3000)
                S.spinCalibrationResult = string.format("измерено %dms для %s", held, session.id)
                S.spinCalibrationError = false
                if S.manualProbe then
                    S.manualProbe.tailUntil = os.clock() + 0.30
                    S.manualProbe.tailReason = "manual_tail"
                end
                S.calibration = nil
                say("CAL", string.format("spin_hold measured=%dms button=%s", held, session.id))
                notify(string.format("Spin hold: %dms (%s). План обновлён.", held, session.id))
                U.setCollapsed(false)
                if not S.closed and S.openPolygonPanel then pcall(S.openPolygonPanel) end
            end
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
        local value = instance:GetAttribute(name)
        if S.recordProbeAttr then pcall(S.recordProbeAttr, name, value) end
        if not allow("attr", label .. "." .. tostring(name), 4, 12) then return end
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

local function noteHpChange(tracked, oldHP, newHP, at)
    if not tracked or type(oldHP) ~= "number" or type(newHP) ~= "number" then return end
    local change = newHP - oldHP
    if change == 0 then return end
    tracked.lastHpDelta = change
    tracked.lastHpAt = at
    tracked.hpChanges = (tracked.hpChanges or 0) + 1
    if S.test.active and S.test.targetModel == tracked.model then
        S.test.lastHP = newHP
        S.test.lastHpDelta = change
        S.test.lastHpAt = at
        if change < 0 then
            S.test.hpDrops = (S.test.hpDrops or 0) + 1
            if not S.test.firstHpAt then
                S.test.firstHpAt = at
                S.test.firstHpValue = newHP
                S.test.firstHpFrom = oldHP
                S.test.firstHpDelta = change
            end
        end
    end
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
        noteHpChange(enemy, old, newHP, os.clock())
        if allow("thp", label, 10, 20) then
            local delta = type(old) == "number" and deltaText(newHP - old) or "?"
            say("THP", string.format("%s hp=%s delta=%s", label, n(newHP), delta))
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

-- Target / test helpers (observation only)
local function nearestNpc()
    local best, bestDistance = nil, nil
    for _, tracked in ipairs(enemies) do
        if tracked.kind == "npc" and tracked.hum and tracked.hum.Health > 0 then
            local distance = enemyDist(tracked)
            if not best then
                best = tracked
                bestDistance = distance
            elseif distance and (not bestDistance or distance < bestDistance) then
                best = tracked
                bestDistance = distance
            end
        end
    end
    return best, bestDistance
end

local function selectedTarget()
    if S.targetModel and enemyByModel[S.targetModel] then
        local tracked = enemyByModel[S.targetModel]
        if tracked.hum and tracked.hum.Health > 0 then return tracked end
    end
    return nearestNpc()
end

local function resolveActionTarget()
    if S.targetModel then
        local tracked = enemyByModel[S.targetModel]
        if not tracked or tracked.kind ~= "npc" or not tracked.hum or tracked.hum.Health <= 0 then
            return nil, "выбранная цель потеряна"
        end
        return tracked
    end
    local tracked = nearestNpc()
    if not tracked then return nil, "NPC не найден в радиусе " .. RADIUS end
    return tracked
end

local function trackedNpcCount()
    local count = 0
    for _, tracked in ipairs(enemies) do
        if tracked.kind == "npc" and tracked.hum and tracked.hum.Health > 0 then
            count = count + 1
        end
    end
    return count
end

local function trackedPlayerCount()
    local count = 0
    for _, tracked in ipairs(enemies) do
        if tracked.kind == "player" and tracked.hum and tracked.hum.Health > 0 then
            count = count + 1
        end
    end
    return count
end

local function targetMetrics(tracked)
    if not tracked or not tracked.hum then return nil, nil, nil, nil, nil end
    local hp = 0
    pcall(function() hp = tracked.hum.Health end)
    local distance = enemyDist(tracked)
    local vertical = nil
    if currentRoot and tracked.root then
        local okP, playerPos = pcall(function() return currentRoot.Position end)
        local okT, targetPos = pcall(function() return tracked.root.Position end)
        if okP and okT and typeof(playerPos) == "Vector3" and typeof(targetPos) == "Vector3" then
            vertical = playerPos.Y - targetPos.Y
        end
    end
    local full = nil
    if distance and vertical then
        full = math.sqrt(distance * distance + vertical * vertical)
    end
    local age = os.clock() - (tracked.lastSample or os.clock())
    return hp, distance, vertical, age, full
end

local function targetHpDeltaText(tracked)
    if not tracked or type(tracked.lastHpDelta) ~= "number" then return nil end
    local age = os.clock() - (tracked.lastHpAt or os.clock())
    if age > 8 then return nil end
    return deltaText(tracked.lastHpDelta), age
end

local function targetLineText()
    if not S.rec then return "Цель NPC: запись не начата" end
    local tracked = selectedTarget()
    if not tracked then
        if trackedNpcCount() == 0 then
            if trackedPlayerCount() > 0 then
                return "Цель NPC: не найдена (игроки не выбираются)"
            end
            return string.format("Цель NPC: не найдена в радиусе %d", RADIUS)
        end
        return "Цель NPC: не найдена"
    end
    local hp, distance, vertical, _, full = targetMetrics(tracked)
    local delta = targetHpDeltaText(tracked)
    return string.format("Цель %s %s d%s dy%s r%s hp%sc%s",
        tracked.label, tracked.kind,
        distance and string.format("%.1f", distance) or "?",
        vertical and string.format("%.1f", vertical) or "?",
        full and string.format("%.1f", full) or "?",
        hp and n(hp) or "?",
        delta and (" Δ" .. delta) or "")
end

local function nextNpc()
    local list = {}
    for _, tracked in ipairs(enemies) do
        if tracked.kind == "npc" and tracked.hum and tracked.hum.Health > 0 then
            list[#list + 1] = tracked
        end
    end
    if #list == 0 then return nil end
    table.sort(list, function(a, b)
        local da = enemyDist(a) or math.huge
        local db = enemyDist(b) or math.huge
        return da < db
    end)
    if not S.targetModel then return list[1] end
    for index, tracked in ipairs(list) do
        if tracked.model == S.targetModel then
            return list[(index % #list) + 1]
        end
    end
    return list[1]
end

local function relevantTagSnapshot()
    local out = {}
    for _, tag in ipairs({ "BTN_DOWN", "BTN_UP", "ANIM", "ANIMEND", "REMOTE", "HP", "THP" }) do
        out[tag] = S.tags[tag] or 0
    end
    return out
end

local function tagDeltaText(snapshot)
    local parts = {}
    for _, tag in ipairs({ "BTN_DOWN", "BTN_UP", "ANIM", "ANIMEND", "REMOTE", "HP", "THP" }) do
        local delta = (S.tags[tag] or 0) - (snapshot[tag] or 0)
        if delta > 0 then parts[#parts + 1] = tag .. "+" .. delta end
    end
    return #parts > 0 and table.concat(parts, ",") or "none"
end

-- Report and viewer
local V = { frame = nil, pages = {}, page = 1 }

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
    if not V.frame or #V.pages == 0 then return end
    V.page = math.clamp(page, 1, #V.pages)
    V.textLabel.Text = V.pages[V.page]
    V.pageLabel.Text = string.format("Стр. %d / %d", V.page, #V.pages)
    V.prev.Active = V.page > 1
    V.prev.BackgroundTransparency = V.page > 1 and 0 or 0.45
    V.next.Active = V.page < #V.pages
    V.next.BackgroundTransparency = V.page < #V.pages and 0 or 0.45
    if V.scroll then V.scroll.CanvasPosition = Vector2.new(0, 0) end
end

local function openViewer(text, info)
    if not V.frame then return end
    V.text = text or ""
    V.pages = paginate(V.text, REPORT_PAGE_LINES)
    V.info.Text = clean(info or "", 220)
    V.frame.Visible = true
    showPage(1)
end

local function closeViewer()
    if V.frame then V.frame.Visible = false end
    V.text, V.pages = nil, {}
end

local function tryCopy(text)
    if #text > CLIP_SAFE_LIMIT then
        S.clipboardLargeSkips = S.clipboardLargeSkips + 1
        return false, "too_large"
    end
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
    add(string.format("[%s] Input: selected=%s; spin_hold=%s; detected=%s; только явные одиночные тесты",
        caps.inputInjection ~= "none" and "есть" or "НЕТ",
        caps.inputInjection, S.spinBackendName or "none",
        caps.inputDetected ~= "" and caps.inputDetected or "none"))

    add("")
    add("=== Тест атаки и позиции ===")
    add(targetLineText())
    add("Геометрия: dXZ — горизонталь, dy — player.Y-target.Y, r — полное 3D-расстояние.")
    add(string.format("Action candidate: assigned=%s last=%s input=%s; B-ID локален, роль вручную, не доказательство.",
        S.attackButton and S.attackButton.id or "none",
        S.lastButton and S.lastButton.id or "none",
        S.inputBackend and S.inputBackend.name or "none"))
    add(string.format("Single params: tap=%dms spin_hold=%dms; no_loop; position=one CFrame write",
        S.tapMs or 80, S.spinHoldMs or 700))
    add(string.format("P Spin: manual=%dms calibrated=%s button=%s; last plan=%s actual=%s stage=%s; %s",
        S.spinHoldMs or 700,
        S.spinCalibratedMs and (tostring(S.spinCalibratedMs) .. "ms") or "нет",
        tostring(S.spinCalibratedFor or "—"),
        S.lastSpinPlanned and (tostring(S.lastSpinPlanned) .. "ms") or "—",
        S.lastSpinActual and (tostring(S.lastSpinActual) .. "ms") or "—",
        tostring(S.lastSpinStage or "—"),
        clean(S.lastSpinResult or "—", 100)))
    add("P калибровка: " .. clean(S.spinCalibrationResult or "—", 120) ..
        (S.spinCalibrationError and " (ошибка/требуется повтор)" or ""))
    add("P BTN probe: manual=" .. (S.probeBrief and S.probeBrief(S.lastManualProbe) or "—")
        .. "; auto=" .. (S.probeBrief and S.probeBrief(S.lastAutoProbe) or "—"))
    local manualOrder = S.lastManualProbe and table.concat(S.lastManualProbe.order or {}, ",") or "—"
    local autoOrder = S.lastAutoProbe and table.concat(S.lastAutoProbe.order or {}, ",") or "—"
    add("P BTN order: manual=" .. clean(manualOrder, 140) .. "; auto=" .. clean(autoOrder, 140))
    if S.inputLock then
        add("INPUT LOCK: отпускание не подтверждено; повторные действия заблокированы: " ..
            clean(S.inputLock.reason, 120))
    end
    if S.assignMode then add("ASSIGN MODE активен; кнопка ещё не назначена.") end
    if S.positionPreview then
        add(string.format("POSITION PREVIEW: %.1f studs, лимит %d; перемещение не выполнено.",
            S.positionPreview.distance, POSITION_MOVE_LIMIT))
    end
    add("input_sent/absence of API error не доказывает срабатывание игровой кнопки.")
    add("Полигон: " .. clean(S.polyResult, 180) .. "; target=none; no_movement; no_loop.")
    add(string.format("Future modes: normal=%s spin=%s blessing=%s hold=%s (all off, not connected)",
        tostring(S.features.normal), tostring(S.features.spin),
        tostring(S.features.blessing), tostring(S.features.hold)))
    if S.test.active then
        add("Тест атаки активен; итоговая сводка ещё не сформирована.")
    elseif S.test.lastSummary then
        add(S.test.lastSummary)
    else
        add("Тест атаки не запускался.")
    end
    if S.positionTest.active then
        add("Позиционный тест активен; итоговая сводка ещё не сформирована.")
    elseif S.positionTest.lastSummary then
        add(S.positionTest.lastSummary)
    else
        add("Позиционный тест не запускался; перемещение/полёт не реализованы.")
    end
    add("HP и distance — клиентские наблюдения; HP может отображаться с задержкой.")
    add("first_hp_drop считается от предыдущего наблюдённого HP (не от startHP); любое снижение не доказывает попадание игрока.")
    add("=== Прототип v1.9 ===")
    add("Доступно: target HUD и одиночные тесты Normal/Spin/Position — только по явной кнопке, при найденном input backend и назначенной кнопке.")
    add("Нет непрерывного цикла, blessing, auto-dodge и удержания высоты.")
    add("Single attack/Spin используют вручную назначенную кнопку и input backend; B-ID не постоянный.")
    add("Position выполняет один CFrame-тест; серверная приёмка/античит не проверены.")
    add("Для auto-loop нужны успешные одиночные тесты, данные BTN/ANIM/REMOTE и подтверждение движения.")
    if S.clipboardLargeSkips > 0 then
        add(string.format("Крупных копирований отложено (лимит %d байт): %d; используйте страницы/файл.",
            CLIP_SAFE_LIMIT, S.clipboardLargeSkips))
    end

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
local function buildViewer()
    V.frame = mk("Frame", {
        Name = "ReportViewer", AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.94, 0.90),
        BackgroundColor3 = BG, BorderSizePixel = 0, Visible = false, Active = true,
        ClipsDescendants = true, ZIndex = 50,
    }, root)
    corner(V.frame, 12); stroke(V.frame, LINE, 1)

    local vTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = PANEL,
        BorderSizePixel = 0, Text = "  Отчёт (снимок журнала)", TextColor3 = TEXT, TextSize = 16,
        Font = Enum.Font.SourceSansBold, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 51,
    }, V.frame)
    local vp = Instance.new("UIPadding"); vp.PaddingLeft = UDim.new(0, 10); vp.Parent = vTitle

    V.scroll = mk("ScrollingFrame", {
        Position = UDim2.fromOffset(10, 48), Size = UDim2.new(1, -20, 1, -182),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, ScrollBarThickness = 8,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y, ZIndex = 51,
    }, V.frame)
    corner(V.scroll, 8)

    V.textLabel = mk("TextLabel", {
        Position = UDim2.fromOffset(6, 6), Size = UDim2.new(1, -12, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Text = "",
        TextColor3 = TEXT, TextSize = 13, Font = Enum.Font.SourceSans,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, ZIndex = 51,
    }, V.scroll)

    V.info = mk("TextLabel", {
        Position = UDim2.new(0, 10, 1, -130), Size = UDim2.new(1, -20, 0, 28),
        BackgroundTransparency = 1, Text = "", TextColor3 = MUTED, TextSize = 11,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 51,
    }, V.frame)

    V.prev = mk("TextButton", {
        Position = UDim2.new(0, 10, 1, -98), Size = UDim2.fromOffset(48, 36),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "<", TextColor3 = TEXT,
        TextSize = 20, Font = Enum.Font.SourceSansBold, ZIndex = 51,
    }, V.frame)
    corner(V.prev, 8)
    V.next = mk("TextButton", {
        Position = UDim2.new(1, -58, 1, -98), Size = UDim2.fromOffset(48, 36),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = ">", TextColor3 = TEXT,
        TextSize = 20, Font = Enum.Font.SourceSansBold, ZIndex = 51,
    }, V.frame)
    corner(V.next, 8)
    V.pageLabel = mk("TextLabel", {
        Position = UDim2.new(0, 66, 1, -98), Size = UDim2.new(1, -132, 0, 36),
        BackgroundTransparency = 1, Text = "Стр. 1 / 1", TextColor3 = MUTED, TextSize = 12,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center, ZIndex = 51,
    }, V.frame)

    local actionCount = caps.write and 3 or 2
    local function action(index, text, color)
        local cell = 1 / actionCount
        local b = mk("TextButton", {
            Position = UDim2.new(cell * (index - 1), 8, 1, -44),
            Size = UDim2.new(cell, -16, 0, 32), BackgroundColor3 = color,
            BorderSizePixel = 0, Text = text, TextColor3 = TEXT, TextSize = 13,
            Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 51,
        }, V.frame)
        corner(b, 8)
        return b
    end
    local vCopy = action(1, "Копировать стр.", BLUE)
    local vSave = caps.write and action(2, "В файл", PANEL2) or nil
    local vClose = action(actionCount, "Закрыть", DARKRED)

    uiConn(V.prev.Activated:Connect(guard("v-prev", function() showPage(V.page - 1) end)))
    uiConn(V.next.Activated:Connect(guard("v-next", function() showPage(V.page + 1) end)))
    uiConn(vCopy.Activated:Connect(guard("v-copy", function()
        local pageText = V.pages[V.page] or ""
        local ok, err = tryCopy(pageText)
        if ok then
            V.info.Text = string.format("Страница %d/%d скопирована: %d строк, %d КБ",
                V.page, #V.pages, countLines(pageText),
                math.max(1, math.floor(#pageText / 1024)))
        elseif err == "too_large" then
            V.info.Text = "Страница слишком большая для буфера; используйте «В файл»."
        else
            local file, saveErr = trySave(pageText)
            V.info.Text = file and ("Буфер недоступен (" .. clean(err, 60) .. "). Страница сохранена: " .. file)
                or ("Буфер и файл страницы недоступны (" .. clean(err, 50) .. "; " .. clean(saveErr, 50) .. ")")
        end
    end)))
    if vSave then
        uiConn(vSave.Activated:Connect(guard("v-save", function()
            local file, err = trySave(V.text or "")
            V.info.Text = file and ("Сохранено: " .. file) or ("Не сохранено: " .. clean(err, 160))
        end)))
    end
    uiConn(vClose.Activated:Connect(guard("v-close", closeViewer)))
end
buildViewer()
U.rects[#U.rects + 1] = V.frame

notify = function(text, bad)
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
    U.bStart.Active = not S.rec
    U.bStop.Active = S.rec
    U.bStart.BackgroundTransparency = S.rec and 0.45 or 0
    U.bStop.BackgroundTransparency = S.rec and 0 or 0.45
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
    if not U.remoteButton then return end
    local state = remoteShortState()
    U.remoteButton.Text = "R:" .. state
    if state == "rec" then
        U.remoteButton.BackgroundColor3 = GREEN
    elseif state == "on" or state == "arm" or state == "ready" then
        U.remoteButton.BackgroundColor3 = BLUE
    elseif state == "ERR" or state == "pass" then
        U.remoteButton.BackgroundColor3 = DARKRED
    else
        U.remoteButton.BackgroundColor3 = GRAY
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

local function safeInput(method, x, y)
    if type(method) ~= "function" then return false, "input method отсутствует", "method" end
    local pOk, result, err, stage = pcall(method, x, y)
    if not pOk then return false, tostring(result), stage or "exception" end
    if result == false then
        return false, tostring(err or "explicit false"), stage
    end
    if result == nil then
        if err ~= nil then return false, tostring(err), stage end
        return true -- API without a return value: call completed
    end
    if result == true and err == false then
        return false, "nested explicit false", stage
    end
    return true
end

local function setInputLock(reason, backend, x, y)
    S.inputLock = { reason = reason or "release not confirmed", backend = backend,
        x = x, y = y, at = os.clock() }
    say("ACT", string.format("input_lock reason=%s x=%s y=%s", tostring(reason), tostring(x), tostring(y)))
end

local function tryReleaseLock(reason)
    local lock = S.inputLock
    if not lock then return true end
    local ok, err, stage = safeInput(lock.backend and lock.backend.up, lock.x, lock.y)
    if ok then
        S.inputLock = nil
        say("ACT", "release_retry_confirmed reason=" .. tostring(reason or "retry"))
        notify("Отпускание подтверждено; ввод разблокирован.")
        return true
    end
    say("ACT", "release_retry_failed stage=" .. tostring(stage or "up") .. " " .. clean(err, 120))
    notify("Отпускание всё ещё не подтверждено. Действия заблокированы.", true)
    return false
end

local function resolveInputLockForClose()
    if not S.inputLock then return true end
    tryReleaseLock("close UI")
    return S.inputLock == nil
end

local function releaseAction(action, reason)
    if not action or not action.down then return true end
    local ok, err, stage = safeInput(action.backend and action.backend.up, action.x, action.y)
    action.down = false
    if ok then
        say("ACT", "release_confirmed reason=" .. tostring(reason or "stop"))
        return true
    end
    say("ACT", "release_failed stage=" .. tostring(stage or "up") .. " " .. clean(err, 120))
    setInputLock("release failed stage=" .. tostring(stage or "up") .. ": " .. clean(err, 80),
        action.backend, action.x, action.y)
    notify("Отпускание не подтверждено (" .. tostring(stage or "up") ..
        "); действия заблокированы. Нажмите «Повторить отпуск».", true)
    return false, err, stage or "up"
end

local function cancelActions(reason)
    if S.inputLock then tryReleaseLock(reason) end
    local action = S.action
    if action then
        action.cancelled = true
        if action.down then releaseAction(action, reason) end
        say("ACT", "cancel kind=" .. tostring(action.kind) .. " reason=" .. tostring(reason or "stop"))
    end
    local position = S.positionAction
    if position then
        position.cancelled = true
        say("POSMOVE", "cancel reason=" .. tostring(reason or "stop"))
    end
end

local function buildFeatures()
local function cancelSpinCalibration(reason)
    if not S.calibration then return false end
    if S.manualProbe and S.finishProbe then S.finishProbe(S.manualProbe, reason or "cancelled") end
    S.calibration = nil
    S.spinCalibrationResult = "ошибка: " .. tostring(reason or "stop")
    S.spinCalibrationError = true
    say("CAL", "spin_calibration_cancelled reason=" .. tostring(reason or "stop"))
    notify("Калибровка Spin отменена: " .. tostring(reason or "stop"), true)
    return true
end
S.cancelSpinCalibration = cancelSpinCalibration

local function startAttackTest(mode, targetOverride, source)
    if not S.rec then notify("Сначала начните запись.", true); return false end
    if S.poly then notify("Сначала завершите тест на полигоне (STOP).", true); return false end
    if S.test.active then notify("Тест уже идёт. Сначала завершите его.", true); return false end
    if mode ~= "normal" and mode ~= "spin" then
        notify("Выберите режим: Обычная или Spin.", true); return false
    end
    source = source or "manual"
    local target = targetOverride or selectedTarget()
    if not target or target.kind ~= "npc" or not target.hum or target.hum.Health <= 0 then
        notify("NPC не найден в радиусе " .. RADIUS .. ". Включите запись и проверьте полигон.", true)
        return false
    end
    local hp, distance, _, _, full = targetMetrics(target)
    S.targetModel, S.targetLabel, S.targetKind = target.model, target.label, target.kind
    local test = S.test
    test.active = true
    test.mode = mode
    test.targetModel = target.model
    test.targetLabel = target.label
    test.targetKind = target.kind
    test.startAt = os.clock()
    test.startHP = hp
    test.lastHP = hp
    test.startDist = distance
    test.startDist3D = full
    test.startDeaths = S.deaths
    test.startRoot = currentRoot
    test.firstHpAt = nil
    test.firstHpValue = nil
    test.firstHpFrom = nil
    test.firstHpDelta = nil
    test.hpDrops = 0
    test.lastHpAt = nil
    test.lastHpDelta = nil
    test.endAt = nil
    test.endHP = nil
    test.endDist = nil
    test.endDist3D = nil
    test.reason = ""
    test.startTags = relevantTagSnapshot()
    say("TEST", string.format(
        "start mode=%s source=%s target=%s kind=%s dXZ=%s r=%s hp=%s client=1; hostility=unknown; no_loop",
        mode, source, target.label, target.kind,
        distance and string.format("%.1f", distance) or "?",
        full and string.format("%.1f", full) or "?",
        hp and n(hp) or "?"
    ))
    if S.hideTestPanel then pcall(S.hideTestPanel) end
    if source == "single" then
        notify("Одиночный тест " .. (mode == "spin" and "Spin" or "Normal") ..
            ": будет отправлен один ввод; срабатывание не гарантировано.")
    else
        notify("Тест " .. (mode == "spin" and "Spin" or "обычной атаки") ..
            " начат. Это окно наблюдения; ввод выполняете вы вручную.")
    end
    return true
end

local function stopAttackTest(reason)
    local test = S.test
    if not test.active then return false end
    cancelActions(reason or "stop attack")
    local target = test.targetModel and enemyByModel[test.targetModel] or nil
    local endHP = test.lastHP
    local endDist = nil
    local endDist3D = nil
    if target and target.hum then
        local measuredHP, measuredDist, _, _, measured3D = targetMetrics(target)
        if type(measuredHP) == "number" then endHP = measuredHP end
        endDist = measuredDist
        endDist3D = measured3D
    end
    local now = os.clock()
    local duration = test.startAt and math.floor((now - test.startAt) * 1000 + 0.5) or 0
    local firstDelay = test.firstHpAt and test.startAt and math.floor((test.firstHpAt - test.startAt) * 1000 + 0.5) or nil
    local hpDelta = nil
    if type(test.startHP) == "number" and type(endHP) == "number" then
        hpDelta = endHP - test.startHP
    end
    test.active = false
    test.endAt = now
    test.endHP = endHP
    test.endDist = endDist
    test.endDist3D = endDist3D
    test.reason = reason or "manual"
    test.lastHP = endHP
    local firstDrop = "not observed"
    if firstDelay then
        firstDrop = string.format("+%dms from start from=%s to=%s delta=%s",
            firstDelay,
            test.firstHpFrom and n(test.firstHpFrom) or "?",
            test.firstHpValue and n(test.firstHpValue) or "?",
            test.firstHpDelta and deltaText(test.firstHpDelta) or "?")
    end
    local summary = string.format(
        "TEST mode=%s target=%s kind=%s reason=%s window=%dms dXZ_start=%s dXZ_end=%s r_start=%s r_end=%s hp_start=%s hp_end=%s hp_delta=%s first_hp_drop=%s hp_drops=%d tags=%s",
        test.mode, test.targetLabel, test.targetKind, test.reason, duration,
        test.startDist and string.format("%.1f", test.startDist) or "?",
        endDist and string.format("%.1f", endDist) or "?",
        test.startDist3D and string.format("%.1f", test.startDist3D) or "?",
        endDist3D and string.format("%.1f", endDist3D) or "?",
        test.startHP and n(test.startHP) or "?",
        endHP and n(endHP) or "?",
        hpDelta and deltaText(hpDelta) or "?",
        firstDrop, test.hpDrops or 0,
        tagDeltaText(test.startTags)
    )
    test.lastSummary = summary
    say("TEST", "stop " .. summary)
    notify("Тест завершён: " .. test.reason .. ". HP/дистанция — клиентские наблюдения.", false)
    return true
end

local function positionError(tracked)
    if not tracked then return nil end
    local _, _, vertical = targetMetrics(tracked)
    if not vertical then return nil end
    return vertical - (S.positionTest.height or 0), vertical
end

local function startPositionTest(targetOverride, source)
    if not S.rec then notify("Сначала начните запись.", true); return false end
    if S.poly then notify("Сначала завершите тест на полигоне (STOP).", true); return false end
    if S.positionTest.active then notify("Позиционный тест уже включён.", true); return false end
    source = source or "manual"
    local target = targetOverride or selectedTarget()
    if not target or target.kind ~= "npc" or not target.hum or target.hum.Health <= 0 then
        notify("NPC не найден в радиусе " .. RADIUS .. ". Включите запись и проверьте полигон.", true)
        return false
    end
    if not currentRoot then notify("RootPart не найден; позиция недоступна.", true); return false end
    local _, distance, _, _, full = targetMetrics(target)
    S.targetModel, S.targetLabel, S.targetKind = target.model, target.label, target.kind
    local position = S.positionTest
    position.active = true
    position.targetModel = target.model
    position.targetLabel = target.label
    position.startAt = os.clock()
    position.startDist = distance
    position.startDist3D = full
    position.startDeaths = S.deaths
    position.startRoot = currentRoot
    local err, vertical = positionError(target)
    position.startDY = vertical
    say("POS", string.format(
        "start source=%s target=%s kind=%s desired_h=%s dXZ=%s dY=%s r=%s err=%s; movement=%s",
        source, target.label, target.kind, n(position.height),
        distance and string.format("%.1f", distance) or "?",
        vertical and string.format("%.1f", vertical) or "?",
        full and string.format("%.1f", full) or "?",
        err and string.format("%.1f", err) or "?",
        source == "single" and "follows_one_shot" or "none_observation"
    ))
    if S.hideTestPanel then pcall(S.hideTestPanel) end
    if source == "single" then
        notify("Позиционный тест: один CFrame-тест. STOP не отменяет уже выполненное перемещение.")
    else
        notify("Позиционный тест включён: только наблюдение, скрипт не перемещает.")
    end
    return true
end

local function stopPositionTest(reason)
    local position = S.positionTest
    if not position.active then return false end
    cancelActions(reason or "stop position")
    local target = position.targetModel and enemyByModel[position.targetModel] or nil
    local distance, full = nil, nil
    local err, vertical = positionError(target)
    if target then
        local _, measuredDist, _, _, measured3D = targetMetrics(target)
        distance, full = measuredDist, measured3D
    end
    local now = os.clock()
    local duration = position.startAt and math.floor((now - position.startAt) * 1000 + 0.5) or 0
    position.active = false
    position.endDist3D = full
    local summary = string.format(
        "POS target=%s desired_h=%s reason=%s window=%dms dXZ_start=%s dXZ_end=%s dY_start=%s dY_end=%s r_start=%s r_end=%s err_end=%s",
        position.targetLabel, n(position.height), reason or "manual", duration,
        position.startDist and string.format("%.1f", position.startDist) or "?",
        distance and string.format("%.1f", distance) or "?",
        position.startDY and string.format("%.1f", position.startDY) or "?",
        vertical and string.format("%.1f", vertical) or "?",
        position.startDist3D and string.format("%.1f", position.startDist3D) or "?",
        full and string.format("%.1f", full) or "?",
        err and string.format("%.1f", err) or "?"
    )
    position.lastSummary = summary
    say("POS", "stop " .. summary)
    notify("Позиционный тест выключен: " .. (reason or "manual"))
    return true
end

local function samplePosition()
    if not S.positionTest.active then notify("Позиционный тест не включён.", true); return end
    local target = S.positionTest.targetModel and enemyByModel[S.positionTest.targetModel] or nil
    if not target then notify("Цель потеряна.", true); return end
    local _, distance, vertical, _, full = targetMetrics(target)
    local err = positionError(target)
    say("POS", string.format(
        "sample target=%s desired_h=%s dXZ=%s dY=%s r=%s err=%s",
        target.label, n(S.positionTest.height),
        distance and string.format("%.1f", distance) or "?",
        vertical and string.format("%.1f", vertical) or "?",
        full and string.format("%.1f", full) or "?",
        err and string.format("%.1f", err) or "?"
    ))
end

local function beginAssignMode()
    if not S.rec then notify("Сначала начните запись.", true); return end
    if S.inputLock then notify("Сначала подтвердите отпускание ввода.", true); return end
    if S.test.active or S.action or S.positionTest.active or S.positionAction or S.poly then
        notify("Сначала завершите активный тест.", true); return
    end
    S.assignMode = true
    S.assignUntil = os.clock() + ASSIGN_TIMEOUT
    S.positionPreview = nil
    if S.hideTestPanel then pcall(S.hideTestPanel) end
    if S.hidePolygonPanel then pcall(S.hidePolygonPanel) end
    say("CAL", string.format("assign_mode on timeout=%ds panel_hidden=1", ASSIGN_TIMEOUT))
    notify("Режим назначения: нажмите игровую кнопку атаки. Нажатия на панели игнорируются.")
end

local function validateAttackButton()
    local button = S.attackButton
    if not button or not button.button then return false, "кнопка не назначена" end
    local okParent, parent = pcall(function() return button.button.Parent end)
    if not okParent or not parent then return false, "кнопка исчезла" end
    local okVisible, visible = pcall(function() return button.button.Visible end)
    if not okVisible or not visible or not visibleChain(button.button) then
        return false, "кнопка скрыта"
    end
    local viewport = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or nil
    if viewport and (math.floor(viewport.X) ~= button.viewportX or math.floor(viewport.Y) ~= button.viewportY) then
        return false, "размер/ориентация экрана изменились"
    end
    local insetX, insetY = guiInset()
    if math.abs(insetX - (button.insetX or 0)) > 0.5 or math.abs(insetY - (button.insetY or 0)) > 0.5 then
        return false, "GUI inset изменился"
    end
    local okRect, pos, size = pcall(function()
        return button.button.AbsolutePosition, button.button.AbsoluteSize
    end)
    if not okRect or typeof(pos) ~= "Vector2" or typeof(size) ~= "Vector2" then
        return false, "координаты кнопки недоступны"
    end
    if button.x < pos.X or button.x > pos.X + size.X or button.y < pos.Y or button.y > pos.Y + size.Y then
        return false, "координаты устарели"
    end
    local currentId = buttonInfo(button.button)
    if currentId ~= button.id then return false, "B-ID изменился" end
    return true
end

local function runSingleAttack(kind)
    if not S.rec then notify("Сначала начните запись.", true); return end
    if S.assignMode then notify("Сначала завершите режим назначения кнопки.", true); return end
    if S.inputLock then notify("Отпускание ввода не подтверждено. Нажмите «Повторить отпуск».", true); return end
    if S.poly then notify("Сначала завершите тест на полигоне (STOP).", true); return end
    if S.test.active then notify("Сначала завершите текущий тест.", true); return end
    if S.action or S.positionAction then notify("Другое действие уже выполняется.", true); return end
    local backend = S.inputBackend
    if not backend then
        notify("Ввод недоступен: " .. (S.inputBackendWhy ~= "" and S.inputBackendWhy or "backend не найден"), true)
        return
    end
    local button = S.attackButton
    if not button then notify("Сначала назначьте кнопку атаки.", true); return end
    local valid, validationReason = validateAttackButton()
    if not valid then
        S.attackButton = nil
        say("CAL", "validation_failed before_start " .. clean(validationReason, 100))
        notify("Кнопка/координаты устарели: " .. tostring(validationReason) .. ". Назначьте заново.", true)
        return
    end
    local holdBackend = kind == "spin" and S.spinBackend or backend
    if kind == "spin" and (not holdBackend or not holdBackend.hold) then
        notify("Spin hold backend (VIM-touch) недоступен; обычный удар не отправляется.", true)
        return
    end
    if kind ~= "spin" and not backend.click and not backend.hold then
        notify("Backend не поддерживает клик.", true); return
    end
    local target, targetReason = resolveActionTarget()
    if not target then
        notify("Цель: " .. tostring(targetReason or "NPC не найден"), true); return
    end
    S.positionPreview = nil
    if not startAttackTest(kind, target, "single") then return end
    U.setCollapsed(true)
    local action = {
        kind = kind, cancelled = false, down = false,
        x = button.x, y = button.y, backend = holdBackend,
        buttonId = button.id, startedAt = os.clock(),
    }
    S.action = action
    say("ACT", string.format(
        "single_start kind=%s btn=%s class=%s backend=%s x=%.0f y=%.0f; no_loop",
        kind, button.id, button.class, holdBackend.name, button.x, button.y
    ))
    task.spawn(function()
        task.wait(0.15)
        if action.cancelled or not S.rec or S.closed or not S.test.active then
            action.cancelled = true
            if S.action == action then S.action = nil end
            return
        end
        local validNow, validWhy = validateAttackButton()
        if not validNow then
            S.attackButton = nil
            say("CAL", "validation_failed before_input " .. clean(validWhy, 100))
            notify("Кнопка/координаты изменились: " .. tostring(validWhy) .. ". Назначьте заново.", true)
            if S.action == action then S.action = nil end
            if S.test.active then stopAttackTest("button stale") end
            return
        end
        local locked = S.test.targetModel and enemyByModel[S.test.targetModel] or nil
        if not locked or not locked.hum or locked.hum.Health <= 0 then
            say("ACT", "abort target_lost_before_input")
            if S.action == action then S.action = nil end
            if S.test.active then stopAttackTest("target lost") end
            return
        end
        local ok, err, stage
        if kind == "spin" then
            ok, err, stage = safeInput(holdBackend.down, action.x, action.y)
            if ok then
                action.down = true
                local holdStart = os.clock()
                while not action.cancelled do
                    local remaining = ((S.spinHoldMs or 700) / 1000) - (os.clock() - holdStart)
                    if remaining <= 0 then break end
                    task.wait(math.min(HOLD_CHANGE_STEP, remaining))
                    if action.cancelled then break end
                    if holdBackend.change then
                        local changed, changeErr, changeStage = safeInput(
                            holdBackend.change, action.x, action.y)
                        if not changed then
                            say("ACT", "change_failed stage=" .. tostring(changeStage or "change") ..
                                " " .. clean(changeErr, 100))
                        end
                    end
                end
                if action.cancelled then
                    if action.down then releaseAction(action, "spin cancelled") end
                    if S.action == action then S.action = nil end
                    return
                end
                local released, releaseErr, releaseStage = releaseAction(action, "spin release")
                if released then
                    say("ACT", string.format("spin_released held=%dms", S.spinHoldMs or 700))
                else
                    stage = releaseStage or "up"
                    say("ACT", "spin_release_failed stage=" .. tostring(stage) .. " " .. clean(releaseErr, 120))
                    notify("Spin: отпускание не подтверждено (" .. tostring(stage) .. "); действия заблокированы.", true)
                    if S.test.active then stopAttackTest("input release failed") end
                    if S.action == action then S.action = nil end
                    return
                end
            end
        else
            if backend.hold then
                ok, err, stage = safeInput(backend.down, action.x, action.y)
                if ok then
                    action.down = true
                    task.wait(math.max(0.03, (S.tapMs or 80) / 1000))
                    if not action.cancelled then
                        local released, releaseErr, releaseStage = releaseAction(action, "tap release")
                        if released then
                            say("ACT", string.format("tap_released held=%dms", S.tapMs or 80))
                        else
                            ok, err, stage = false, releaseErr, releaseStage or "up"
                        end
                    end
                end
            elseif backend.click then
                ok, err, stage = safeInput(backend.click, action.x, action.y)
            end
        end
        if action.cancelled or S.closed then
            if action.down then releaseAction(action, "cancelled after input") end
            if S.action == action then S.action = nil end
            return
        end
        if not ok then
            say("ACT", "input_failed kind=" .. tostring(kind) .. " stage=" .. tostring(stage or "?") ..
                " " .. clean(err, 120))
            notify("Одиночный тест: ошибка " .. tostring(stage or "input") .. "; см. ACT.", true)
            if S.test.active then stopAttackTest("input failed") end
            if S.action == action then S.action = nil end
            return
        end
        say("ACT", "input_sent kind=" .. tostring(kind) .. "; activation=unverified")
        notify("Ввод отправлен без ошибки, но срабатывание кнопки не подтверждено.")
        task.wait(2.0)
        if action.cancelled then
            if action.down then releaseAction(action, "cancelled observation") end
            if S.action == action then S.action = nil end
            return
        end
        if S.action == action then S.action = nil end
        if S.test.active then stopAttackTest("single action") end
    end)
end

local function clearPositionPreview(reason)
    if S.positionPreview then
        S.positionPreview = nil
        say("POSPREVIEW", "clear reason=" .. tostring(reason or "manual"))
    end
end

local function runSinglePosition()
    if not S.rec then notify("Сначала начните запись.", true); return end
    if S.assignMode then notify("Сначала завершите режим назначения кнопки.", true); return end
    if S.inputLock then notify("Отпускание ввода не подтверждено; действие заблокировано.", true); return end
    if S.poly then notify("Сначала завершите тест на полигоне (STOP).", true); return end
    if S.test.active or S.positionTest.active then notify("Сначала завершите текущий тест.", true); return end
    if S.action or S.positionAction then notify("Другое действие уже выполняется.", true); return end
    local preview = S.positionPreview
    if preview then
        if os.clock() - preview.at > POSITION_PREVIEW_TIMEOUT then
            clearPositionPreview("preview timeout")
            notify("Предпросмотр позиции устарел. Нажмите «1 позиция» заново.", true)
            return
        end
        if S.targetModel ~= preview.targetModel then
            clearPositionPreview("target changed")
            notify("Цель изменилась после предпросмотра. Назначьте и проверьте заново.", true)
            return
        end
        if currentRoot ~= preview.root or currentHum ~= preview.hum or not currentHum or currentHum.Health <= 0
            or S.deaths > preview.startDeaths then
            clearPositionPreview("character/root changed")
            notify("Персонаж/root изменились после предпросмотра. Повторите предпросмотр.", true)
            return
        end
        local liveTarget = preview.targetModel and enemyByModel[preview.targetModel] or nil
        if not liveTarget or liveTarget.kind ~= "npc" or not liveTarget.hum or liveTarget.hum.Health <= 0 or not liveTarget.root then
            clearPositionPreview("target lost")
            notify("Выбранная цель потеряна; другого NPC не подставляю. Назначьте цель заново.", true)
            return
        end
        local okRoot, rootPos = pcall(function() return currentRoot.Position end)
        local okTarget, targetPos = pcall(function() return liveTarget.root.Position end)
        if not okRoot or not okTarget or typeof(rootPos) ~= "Vector3" or typeof(targetPos) ~= "Vector3" then
            clearPositionPreview("position unavailable")
            notify("Позиция недоступна; перемещение отменено.", true)
            return
        end
        if (rootPos - preview.rootPos).Magnitude > POSITION_ROOT_SLOP then
            clearPositionPreview("root moved")
            notify("Вы переместились после предпросмотра. Повторите предпросмотр.", true)
            return
        end
        if (targetPos - preview.targetPos).Magnitude > POSITION_TARGET_SLOP then
            clearPositionPreview("target moved")
            notify("Цель сдвинулась после предпросмотра. Повторите предпросмотр.", true)
            return
        end
        if S.positionTest.height ~= preview.height then
            clearPositionPreview("height changed")
            notify("Высота изменилась после предпросмотра. Повторите предпросмотр.", true)
            return
        end
        local desiredPos = Vector3.new(targetPos.X, targetPos.Y + preview.height, targetPos.Z)
        local distance = (desiredPos - rootPos).Magnitude
        if distance > POSITION_MOVE_LIMIT then
            clearPositionPreview("distance limit")
            notify(string.format("Перемещение %.1f > лимита %d. Предпросмотр отменён.", distance, POSITION_MOVE_LIMIT), true)
            return
        end
        if not startPositionTest(liveTarget, "single") then return end
        U.setCollapsed(true)
        clearPositionPreview("confirmed")
        local action = { cancelled = false, startedAt = os.clock(), targetModel = preview.targetModel,
            targetPos = targetPos, rootRef = currentRoot, humRef = currentHum, rootPos = rootPos,
            startDeaths = S.deaths, previewDistance = distance }
        S.positionAction = action
        say("POSMOVE", string.format(
            "confirmed one_shot distance=%.1f limit=%d; STOP не отменяет уже выполненное; fall/server_return possible",
            distance, POSITION_MOVE_LIMIT
        ))
        task.spawn(function()
            task.wait(0.15)
            if action.cancelled or not S.rec or S.closed or not S.positionTest.active then
                action.cancelled = true
                if S.positionAction == action then S.positionAction = nil end
                return
            end
            local liveNow = action.targetModel and enemyByModel[action.targetModel] or nil
            if not liveNow or liveNow.kind ~= "npc" or not liveNow.hum or liveNow.hum.Health <= 0 or not liveNow.root
                or S.targetModel ~= action.targetModel then
                say("POSMOVE", "abort target_lost_or_changed_before_move")
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("target lost") end
                return
            end
            if currentRoot ~= action.rootRef or currentHum ~= action.humRef or not currentHum
                or currentHum.Health <= 0 or S.deaths > action.startDeaths then
                say("POSMOVE", "abort character_or_root_changed_before_move")
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("character changed") end
                return
            end
            if action.cancelled then
                if S.positionAction == action then S.positionAction = nil end
                return
            end
            local okTarget, targetPos = pcall(function() return liveNow.root.Position end)
            local okBefore, before = pcall(function() return currentRoot.Position end)
            if not okTarget or not okBefore or typeof(targetPos) ~= "Vector3" or typeof(before) ~= "Vector3" then
                say("POSMOVE", "abort position_unavailable")
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("position unavailable") end
                return
            end
            if (targetPos - action.targetPos).Magnitude > POSITION_TARGET_SLOP then
                say("POSMOVE", "abort target_moved_before_move")
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("target moved") end
                return
            end
            if (before - action.rootPos).Magnitude > POSITION_ROOT_SLOP then
                say("POSMOVE", "abort root_moved_before_move")
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("root moved") end
                return
            end
            local desiredPos = Vector3.new(targetPos.X, targetPos.Y + (S.positionTest.height or 0), targetPos.Z)
            local distance = (desiredPos - before).Magnitude
            if distance > POSITION_MOVE_LIMIT then
                say("POSMOVE", string.format("abort distance %.1f > limit %d", distance, POSITION_MOVE_LIMIT))
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("distance limit") end
                return
            end
            local probeOk, probeErr = pcall(function() currentRoot.CFrame = currentRoot.CFrame end)
            if not probeOk then
                say("POSMOVE", "cframe_write_blocked " .. clean(probeErr, 120))
                notify("CFrame-запись недоступна; позиционный тест не выполнен.", true)
                if S.positionAction == action then S.positionAction = nil end
                if S.positionTest.active then stopPositionTest("cframe write blocked") end
                return
            end
            local desired = CFrame.new(desiredPos) * currentRoot.CFrame.Rotation
            say("POSMOVE", string.format(
                "before x=%.1f y=%.1f z=%.1f -> desired x=%.1f y=%.1f z=%.1f height=%s dist=%.1f",
                before.X, before.Y, before.Z, desiredPos.X, desiredPos.Y, desiredPos.Z,
                n(S.positionTest.height), distance
            ))
            local ok, err = pcall(function() currentRoot.CFrame = desired end)
            say("POSMOVE", string.format("write_result ok=%s err=%s", tostring(ok), clean(err, 100)))
            if not ok then notify("CFrame-запись вернула ошибку; см. POSMOVE.", true) end
            task.wait(0.8)
            local after
            local okAfter, afterValue = pcall(function() return currentRoot.Position end)
            if okAfter and typeof(afterValue) == "Vector3" then after = afterValue end
            if after then
                local dx, dz = after.X - targetPos.X, after.Z - targetPos.Z
                local dXZ = math.sqrt(dx * dx + dz * dz)
                local dy = after.Y - targetPos.Y
                local r = math.sqrt(dXZ * dXZ + dy * dy)
                say("POSMOVE", string.format(
                    "after x=%.1f y=%.1f z=%.1f dXZ=%.1f dy=%.1f r=%.1f; server_acceptance=unverified; fall/server_return_possible",
                    after.X, after.Y, after.Z, dXZ, dy, r
                ))
            else
                say("POSMOVE", "after position unavailable")
            end
            if S.positionAction == action then S.positionAction = nil end
            if S.positionTest.active then stopPositionTest("single move") end
        end)
        return
    end
    if not currentRoot or not currentHum or currentHum.Health <= 0 then
        notify("Персонаж/root недоступны.", true); return
    end
    local target, targetReason = resolveActionTarget()
    if not target or target.kind ~= "npc" or not target.root then
        notify("Цель: " .. tostring(targetReason or "NPC не найден"), true); return
    end
    local okRoot, rootPos = pcall(function() return currentRoot.Position end)
    local okTarget, targetPos = pcall(function() return target.root.Position end)
    if not okRoot or not okTarget or typeof(rootPos) ~= "Vector3" or typeof(targetPos) ~= "Vector3" then
        notify("Позиция недоступна.", true); return
    end
    local desiredPos = Vector3.new(targetPos.X, targetPos.Y + (S.positionTest.height or 0), targetPos.Z)
    local distance = (desiredPos - rootPos).Magnitude
    if distance > POSITION_MOVE_LIMIT then
        notify(string.format("Перемещение %.1f > лимита %d. Уменьшите высоту/смените цель.", distance, POSITION_MOVE_LIMIT), true)
        return
    end
    S.targetModel, S.targetLabel, S.targetKind = target.model, target.label, target.kind
    S.positionPreview = {
        targetModel = target.model, targetLabel = target.label, target = target,
        root = currentRoot, hum = currentHum, rootPos = rootPos, targetPos = targetPos,
        height = S.positionTest.height or 0, distance = distance,
        startDeaths = S.deaths, at = os.clock(),
    }
    say("POSPREVIEW", string.format(
        "target=%s root x=%.1f y=%.1f z=%.1f target x=%.1f y=%.1f z=%.1f height=%s distance=%.1f limit=%d",
        target.label, rootPos.X, rootPos.Y, rootPos.Z, targetPos.X, targetPos.Y, targetPos.Z,
        n(S.positionTest.height), distance, POSITION_MOVE_LIMIT
    ))
    notify(string.format(
        "Предпросмотр: %.1f studs (лимит %d). Нажмите «Подтвердить %.0f». STOP не отменяет уже выполненное; возможно падение/возврат сервером.",
        distance, POSITION_MOVE_LIMIT, distance))
end

local function cancelPoly(reason)
    local poly = S.poly
    if not poly then return false end
    poly.cancelled = true
    local releaseOk, releaseErr, releaseStage = true, nil, nil
    if poly.kind == "spin" then
        if poly.downAt then
            S.lastSpinActual = math.floor((os.clock() - poly.downAt) * 1000 + 0.5)
        end
        if poly.down then
            releaseOk, releaseErr, releaseStage = releaseAction(poly, reason or "poly stop")
        end
        if releaseOk then
            S.lastSpinStage = nil
            S.lastSpinResult = "остановлено во время Spin; up подтверждён"
        else
            S.lastSpinStage = releaseStage or "up"
            S.lastSpinResult = "остановлено; ошибка up: " .. clean(releaseErr or releaseStage, 80) .. "; INPUT LOCK"
        end
    elseif poly.down then
        releaseOk, releaseErr, releaseStage = releaseAction(poly, reason or "poly stop")
    end
    poly.active = false
    S.polyResult = "Полигон: остановлено (" .. tostring(reason or "STOP") .. ")" ..
        (S.inputLock and "; INPUT LOCK" or "; отпускание подтверждено")
    if poly.kind == "spin" and S.autoProbe and S.finishProbe then
        S.finishProbe(S.autoProbe, "cancelled")
    end
    say("POLY", "stop reason=" .. tostring(reason or "STOP") ..
        "; input_lock=" .. tostring(S.inputLock ~= nil) ..
        "; release_stage=" .. tostring(releaseStage or (releaseOk and "ok" or "?")))
    S.poly = nil
    notify(S.polyResult, S.inputLock ~= nil)
    return true
end

local function runPolygonAttack(kind)
    if not S.rec then notify("Сначала начните запись.", true); return end
    if S.assignMode then notify("Сначала завершите режим назначения кнопки.", true); return end
    if S.inputLock then notify("INPUT LOCK: сначала подтвердите отпускание.", true); return end
    if S.test.active or S.action or S.positionTest.active or S.positionAction or S.poly then
        notify("Сначала завершите активный тест.", true); return
    end
    if kind ~= "normal" and kind ~= "spin" then return end
    if kind == "spin" then
        S.lastSpinPlanned = math.clamp(math.floor((S.spinHoldMs or 700) + 0.5), SPIN_MIN_HOLD, SPIN_MAX_HOLD)
        S.lastSpinActual, S.lastSpinStage = nil, nil
        S.lastSpinResult = "не запущен: проверка предусловий"
        S.lastAutoProbe = nil
    end
    local backend = S.inputBackend
    if not backend then notify("Input: none — ввод недоступен.", true); return end
    local button = S.attackButton
    if not button then notify("Сначала назначьте кнопку атаки.", true); return end
    local valid, why = validateAttackButton()
    if not valid then
        S.attackButton = nil
        notify("Кнопка/координаты устарели: " .. tostring(why) .. ". Назначьте заново.", true)
        return
    end
    local holdBackend = backend
    if kind == "spin" then holdBackend = S.spinBackend end
    if kind == "spin" and (not holdBackend or not holdBackend.hold) then
        notify("Spin hold backend недоступен; обычный удар не отправляется.", true); return
    end
    if kind ~= "spin" and not backend.click and not backend.hold then notify("Backend не поддерживает click.", true); return end
    if kind == "spin" and S.newProbe then
        S.autoProbe = S.newProbe("auto")
        S.lastAutoProbe = nil
    end
    local holdMs = math.clamp(math.floor((S.spinHoldMs or 700) + 0.5), SPIN_MIN_HOLD, SPIN_MAX_HOLD)
    local inputX, inputY = button.x, button.y
    if kind == "spin" and S.spinPoint then
        inputX, inputY = S.spinPoint.x, S.spinPoint.y
    elseif kind == "spin" and button.button then
        pcall(function()
            local pos, size = button.button.AbsolutePosition, button.button.AbsoluteSize
            if typeof(pos) == "Vector2" and typeof(size) == "Vector2" then
                inputX, inputY = pos.X + size.X / 2, pos.Y + size.Y / 2
            end
        end)
    end
    local poly = { active = true, kind = kind, cancelled = false, down = false,
        backend = holdBackend, x = inputX, y = inputY, buttonId = button.id,
        startDeaths = S.deaths, startRoot = currentRoot, startedAt = os.clock(),
        holdMs = holdMs, downAt = nil }
    S.poly = poly
    if kind == "spin" then
        S.spinHoldMs = holdMs
        S.lastSpinPlanned, S.lastSpinActual, S.lastSpinStage = holdMs, nil, nil
        S.lastSpinResult = "выполняется: один down/up, без цикла"
    else
        S.lastNormalResult = nil
    end
    S.polyResult = (kind == "spin" and "Spin" or "Обычная") .. ": выполняется..."
    say("POLY", string.format(
        "start kind=%s btn=%s backend=%s hold=%d point=%.0f,%.0f assigned=%.0f,%.0f; target=none; no_movement; one_action",
        kind, button.id, holdBackend.name, kind == "spin" and holdMs or 0,
        inputX, inputY, button.x, button.y))
    if S.hidePolygonPanel then pcall(S.hidePolygonPanel) end
    U.setCollapsed(true)
    task.spawn(function()
        task.wait(0.15)
        if poly.cancelled or not S.rec or S.closed or S.poly ~= poly then
            if S.poly == poly then S.poly = nil end
            return
        end
        local validNow, validWhy = validateAttackButton()
        if not validNow then
            S.attackButton = nil
            S.polyResult = "Ошибка: кнопка устарела (" .. tostring(validWhy) .. ")"
            if kind == "spin" then
                S.lastSpinStage = nil
                S.lastSpinActual = nil
                S.lastSpinResult = "не запущен: кнопка устарела (" .. clean(validWhy, 60) .. ")"
                if S.autoProbe and S.finishProbe then S.finishProbe(S.autoProbe, "validation_failed") end
            end
            say("POLY", "validation_failed " .. clean(validWhy, 100))
            S.poly = nil
            if not S.closed and S.openPolygonPanel then pcall(S.openPolygonPanel) end
            return
        end
        if kind == "spin" then
            local ok, err, stage = safeInput(holdBackend.down, poly.x, poly.y)
            if ok then
                poly.down = true
                poly.downAt = os.clock()
                say("POLY", string.format("spin_down accepted planned=%dms", poly.holdMs))
                if poly.cancelled then
                    local released, releaseErr, releaseStage = releaseAction(poly, "poly spin cancelled")
                    if not released then S.lastSpinStage = releaseStage or "up" end
                    S.lastSpinActual = 0
                    if S.poly == poly then S.poly = nil end
                    return
                end
                local holdStart = os.clock()
                while not poly.cancelled do
                    local remaining = (poly.holdMs / 1000) - (os.clock() - holdStart)
                    if remaining <= 0 then break end
                    task.wait(math.min(HOLD_CHANGE_STEP, remaining))
                    if poly.cancelled then break end
                    if holdBackend.change then
                        local changed, changeErr, changeStage = safeInput(
                            holdBackend.change, poly.x, poly.y)
                        if not changed then
                            say("POLY", "change_failed stage=" .. tostring(changeStage or "change") ..
                                " " .. clean(changeErr, 100))
                        end
                    end
                end
                local beforeUp = os.clock()
                poly.actualMs = math.floor((beforeUp - poly.downAt) * 1000 + 0.5)
                S.lastSpinActual = poly.actualMs
                say("POLY", string.format("spin_up begin actual=%dms", poly.actualMs))
                if poly.cancelled then
                    if poly.down then releaseAction(poly, "poly spin cancelled") end
                    if S.poly == poly then S.poly = nil end
                    return
                end
                local released, releaseErr, releaseStage = releaseAction(poly, "poly spin release")
                if not released then
                    S.lastSpinStage = releaseStage or "up"
                    S.lastSpinResult = "ошибка up; отпускание не подтверждено (INPUT LOCK)"
                    S.polyResult = "Spin: ошибка " .. tostring(S.lastSpinStage) .. "; INPUT LOCK"
                    say("POLY", "release_failed stage=" .. tostring(S.lastSpinStage) ..
                        " " .. clean(releaseErr, 120))
                else
                    task.wait(0.20)
                    if poly.cancelled or S.poly ~= poly then
                        if S.poly == poly then S.poly = nil end
                        return
                    end
                    S.lastSpinStage = nil
                    local probe = S.autoProbe
                    local holdSeen = S.probeCount and (S.probeCount(probe, "InputBegan") > 0
                        or S.probeCount(probe, "MouseButton1Down") > 0) or false
                    local upSeen = S.probeCount and (S.probeCount(probe, "InputEnded") > 0
                        or S.probeCount(probe, "MouseButton1Up") > 0) or false
                    local chargeSeen = S.probeAttrCount and S.probeAttrCount(probe, "BAG_ChargeAt") > 0 or false
                    if not holdSeen then
                        S.lastSpinResult = "Hold нет; Spin не доказан"
                        S.polyResult = "Spin: hold не наблюдался на кнопке; обычный удар возможен"
                    elseif not upSeen then
                        S.lastSpinResult = "Up нет; Spin не доказан"
                        S.polyResult = "Spin: up не наблюдался на кнопке; Spin не подтверждён"
                    elseif chargeSeen then
                        S.lastSpinResult = "Btn down/up + BAG; Spin не доказан"
                        S.polyResult = "Spin: down/up + BAG_ChargeAt; визуальный Spin не доказан"
                    else
                        S.lastSpinResult = "Btn down/up; BAG нет; Spin не доказан"
                        S.polyResult = "Spin: down/up без BAG_ChargeAt; Spin не подтверждён"
                    end
                    say("POLY", string.format(
                        "input_sent kind=spin backend=%s planned=%dms actual=%dms button=%s; activation=unverified",
                        holdBackend.name, poly.holdMs, poly.actualMs or 0,
                        S.probeBrief and S.probeBrief(probe) or "no_probe"))
                end
            else
                S.lastSpinStage = stage or "down"
                S.lastSpinActual = nil
                S.lastSpinResult = "ошибка " .. tostring(S.lastSpinStage) .. ": " .. clean(err, 100)
                S.polyResult = "Spin: ошибка " .. tostring(S.lastSpinStage) .. ": " .. clean(err, 120)
                say("POLY", "input_failed stage=" .. tostring(S.lastSpinStage) .. " " .. clean(err, 120))
            end
        else
            local ok, err, stage
            if backend.hold then
                ok, err, stage = safeInput(backend.down, poly.x, poly.y)
                if ok then
                    poly.down = true
                    task.wait(math.max(0.03, (S.tapMs or 80) / 1000))
                    if not poly.cancelled then
                        local released, releaseErr, releaseStage = releaseAction(poly, "poly tap release")
                        if not released then
                            S.polyResult = "Обычная: ошибка " .. tostring(releaseStage or "up") .. "; INPUT LOCK"
                            say("POLY", "release_failed stage=" .. tostring(releaseStage or "up") ..
                                " " .. clean(releaseErr, 120))
                        elseif ok then
                            S.polyResult = "Обычная: down+up без ошибки; попадание НЕ подтверждено"
                            say("POLY", "input_sent kind=normal; activation=unverified")
                        end
                    end
                else
                    S.polyResult = "Обычная: ошибка " .. tostring(stage or "input") .. ": " .. clean(err, 120)
                    say("POLY", "input_failed stage=" .. tostring(stage or "input") .. " " .. clean(err, 120))
                end
            elseif backend.click then
                ok, err, stage = safeInput(backend.click, poly.x, poly.y)
                if ok then
                    S.polyResult = "Обычная: click без ошибки; попадание НЕ подтверждено"
                    say("POLY", "input_sent kind=normal; activation=unverified")
                else
                    S.polyResult = "Обычная: ошибка " .. tostring(stage or "click") .. ": " .. clean(err, 120)
                    say("POLY", "input_failed stage=" .. tostring(stage or "click") .. " " .. clean(err, 120))
                end
            end
        end
        poly.active = false
        poly.down = false
        if S.poly == poly then S.poly = nil end
        if kind == "spin" and S.autoProbe and S.finishProbe then
            S.finishProbe(S.autoProbe, "test_end")
        end
        say("POLY", "done kind=" .. tostring(kind) .. "; result=" .. clean(S.polyResult, 140))
        notify(S.polyResult, S.inputLock ~= nil)
        if not S.closed and S.openPolygonPanel then pcall(S.openPolygonPanel) end
    end)
end

local function stopAllTests(reason)
    local hadPoly = S.poly ~= nil
    local hadCalibration = S.calibration ~= nil
    if S.calibration then cancelSpinCalibration(reason or "big stop") end
    cancelActions(reason or "big stop")
    if S.poly then cancelPoly(reason or "big stop") end
    local had = S.test.active or S.positionTest.active or S.action or S.positionAction
        or S.inputLock or hadPoly or hadCalibration
    if S.test.active then stopAttackTest(reason or "big stop") end
    if S.positionTest.active then stopPositionTest(reason or "big stop") end
    S.features.normal, S.features.spin, S.features.blessing, S.features.hold = false, false, false, false
    S.assignMode, S.assignUntil, S.positionPreview = false, nil, nil
    if S.inputLock then
        say("TEST", "all_stop_with_input_lock reason=" .. tostring(reason or "manual"))
        notify("Действия остановлены, но отпускание ввода НЕ подтверждено. Нажмите «Повторить отпуск».", true)
    elseif had then
        say("TEST", "all_stop reason=" .. tostring(reason or "manual") .. "; future_modes=off")
        notify("Активные действия остановлены; автоцикл не включён.")
    else
        notify("Активные действия уже выключены.")
    end
end
S.stopAllTests = stopAllTests

local function monitorTests()
    if S.test.active then
        if not S.rec then
            stopAttackTest("recording stopped")
        elseif S.deaths > (S.test.startDeaths or 0) then
            stopAttackTest("player died")
        elseif S.test.startRoot and currentRoot ~= S.test.startRoot then
            stopAttackTest("character changed")
        else
            local target = S.test.targetModel and enemyByModel[S.test.targetModel] or nil
            if not target or not target.hum or target.hum.Health <= 0 then
                stopAttackTest("target lost")
            end
        end
    end
    if S.positionTest.active then
        if not S.rec then
            stopPositionTest("recording stopped")
        elseif S.deaths > (S.positionTest.startDeaths or S.deaths) then
            stopPositionTest("player died")
        elseif S.positionTest.startRoot and currentRoot ~= S.positionTest.startRoot then
            stopPositionTest("character changed")
        elseif not currentRoot then
            stopPositionTest("root lost")
        else
            local target = S.positionTest.targetModel and enemyByModel[S.positionTest.targetModel] or nil
            if not target or not target.hum or target.hum.Health <= 0 then
                stopPositionTest("target lost")
            end
        end
    end
    if S.poly then
        local poly = S.poly
        if not S.rec then
            cancelPoly("recording stopped")
        elseif S.closed or S.deaths > (poly.startDeaths or 0)
            or (poly.startRoot and currentRoot ~= poly.startRoot)
            or not currentHum or currentHum.Health <= 0 then
            cancelPoly("player/character changed")
        end
    end
end

-- Test panel (observation only; no movement/attack actions)
local function createTestPanel()
    local panelWidth = math.floor((Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.X or 800) * 0.94)
    local panelHeight = math.floor((Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.Y or 450) * 0.90)
    local panel = mk("Frame", {
        Name = "TestPanel", AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(panelWidth, panelHeight),
        BackgroundColor3 = BG, BorderSizePixel = 0, Visible = false, Active = true,
        ClipsDescendants = true, ZIndex = 45,
    }, root)
    corner(panel, 12)
    stroke(panel, LINE, 1)
    U.rects[#U.rects + 1] = panel

    local title = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = PANEL, BorderSizePixel = 0,
        Text = "  Тест атаки и позиции",
        TextColor3 = TEXT, TextSize = 16, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 46,
    }, panel)
    local titlePadding = Instance.new("UIPadding")
    titlePadding.PaddingLeft = UDim.new(0, 10)
    titlePadding.Parent = title

    local closePanelButton = mk("TextButton", {
        Position = UDim2.new(1, -46, 0, 5), Size = UDim2.fromOffset(36, 30),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "X", TextColor3 = TEXT,
        TextSize = 14, Font = Enum.Font.SourceSansBold, ZIndex = 47,
    }, panel)
    corner(closePanelButton, 7)

    local info = mk("TextLabel", {
        Position = UDim2.fromOffset(10, 44), Size = UDim2.new(1, -20, 0, 50),
        BackgroundTransparency = 1, Text = "", TextColor3 = MUTED, TextSize = 11,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 46,
    }, panel)

    local scroll = mk("ScrollingFrame", {
        Position = UDim2.fromOffset(10, 98), Size = UDim2.new(1, -20, 1, -160),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, ScrollBarThickness = 8,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y, ZIndex = 46,
    }, panel)
    corner(scroll, 8)
    local content = mk("Frame", {
        Position = UDim2.fromOffset(6, 6), Size = UDim2.new(1, -12, 0, 650),
        BackgroundTransparency = 1, ZIndex = 46,
    }, scroll)

    local function pbutton(text, x, y, width, height, color, parent)
        local b = mk("TextButton", {
            Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(width, height),
            BackgroundColor3 = color, BorderSizePixel = 0, Text = text,
            TextColor3 = TEXT, TextSize = 12, Font = Enum.Font.SourceSansBold,
            TextWrapped = true, AutoButtonColor = true, ZIndex = 47,
        }, parent or content)
        corner(b, 7)
        return b
    end

    local innerWidth = math.max(220, panelWidth - 32)
    local half = math.floor((innerWidth - 8) / 2)
    local third = math.floor((innerWidth - 16) / 3)

    local targetTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1, Text = "Цель для наблюдения (NPC, не «враг»)",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 47,
    }, content)
    local bNear = pbutton("Ближайший", 0, 22, third - 2, 32, BLUE)
    local bNext = pbutton("Следующий", third + 4, 22, third - 2, 32, PANEL2)
    local bClearTarget = pbutton("Сброс", (third + 4) * 2, 22, third - 2, 32, GRAY)

    local attackTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 62), Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1, Text = "Тест атаки (действия выполняются вручную)",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 47,
    }, content)
    local bModeNormal = pbutton("Обычная", 0, 84, third - 2, 34, PANEL2)
    local bModeSpin = pbutton("Spin", third + 4, 84, third - 2, 34, PANEL2)
    local bModeOff = pbutton("Выкл", (third + 4) * 2, 84, third - 2, 34, GRAY)

    local bStartTest = pbutton("Начать тест", 0, 124, half, 40, GREEN)
    local bStopTest = pbutton("Завершить", half + 8, 124, half, 40, RED)
    local testMetrics = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 170), Size = UDim2.new(1, 0, 0, 54),
        BackgroundTransparency = 1, Text = "Тест не запускался.", TextColor3 = MUTED,
        TextSize = 10, Font = Enum.Font.SourceSans, TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 47,
    }, content)

    local positionTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 228), Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1, Text = "Позиция над целью (только наблюдение)",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 47,
    }, content)
    local bMinus5 = pbutton("-5", 0, 250, 42, 32, PANEL2)
    local bMinus1 = pbutton("-1", 46, 250, 42, 32, PANEL2)
    local heightLabel = mk("TextLabel", {
        Position = UDim2.fromOffset(92, 250), Size = UDim2.fromOffset(math.max(64, innerWidth - 190), 32),
        BackgroundColor3 = PANEL, BorderSizePixel = 0, Text = "Высота: 6",
        TextColor3 = TEXT, TextSize = 12, Font = Enum.Font.SourceSansBold, ZIndex = 47,
    }, content)
    corner(heightLabel, 7)
    local bPlus1 = pbutton("+1", innerWidth - 90, 250, 42, 32, PANEL2)
    local bPlus5 = pbutton("+5", innerWidth - 44, 250, 42, 32, PANEL2)

    local bPositionToggle = pbutton("Позиция: вкл", 0, 290, half, 38, BLUE)
    local bSamplePosition = pbutton("Снять точку", half + 8, 290, half, 38, PANEL2)
    local positionMetrics = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 334), Size = UDim2.new(1, 0, 0, 52),
        BackgroundTransparency = 1, Text = "Позиционный тест выключен.",
        TextColor3 = MUTED, TextSize = 10, Font = Enum.Font.SourceSans,
        TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 47,
    }, content)

    local protoTitle = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 392), Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1, Text = "Прототип: одиночные действия (без цикла)",
        TextColor3 = TEXT, TextSize = 10, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 47,
    }, content)
    local protoStatus = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 414), Size = UDim2.new(1, 0, 0, 48),
        BackgroundTransparency = 1, Text = "Btn: не назначена | Input: проверка",
        TextColor3 = MUTED, TextSize = 9, Font = Enum.Font.SourceSans,
        TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 47,
    }, content)
    local bAssign = pbutton("Захватить B-ID", 0, 466, half, 34, PANEL2)
    local bNormalAction = pbutton("1 обычная", half + 8, 466, half, 34, GREEN)
    local bSpinAction = pbutton("1 Spin 700ms", 0, 506, half, 34, BLUE)
    local bPositionAction = pbutton("1 позиция", half + 8, 506, half, 34, BLUE)
    local bRelease = pbutton("Повторить отпуск", 0, 546, innerWidth, 32, GRAY)
    local protoNote = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 586), Size = UDim2.new(1, 0, 0, 50),
        BackgroundTransparency = 1,
        Text = "B-ID локален; роль вручную. Позиция сначала показывает дистанцию, затем требует подтверждение. STOP не отменяет уже выполненное; возможно падение/возврат сервером.",
        TextColor3 = MUTED, TextSize = 9, Font = Enum.Font.SourceSans,
        TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 47,
    }, content)

    local bigStop = mk("TextButton", {
        Position = UDim2.new(0, 10, 1, -54), Size = UDim2.new(1, -20, 0, 44),
        BackgroundColor3 = RED, BorderSizePixel = 0, Text = "СТОП: тест / позиция",
        TextColor3 = Color3.fromRGB(255, 255, 255), TextSize = 15,
        Font = Enum.Font.SourceSansBold, ZIndex = 48,
    }, panel)
    corner(bigStop, 8)

    local testUI = S.testUI
    testUI.panel, testUI.info, testUI.content = panel, info, content
    testUI.targetButtons = { bNear, bNext, bClearTarget }
    testUI.modeButtons = { normal = bModeNormal, spin = bModeSpin, off = bModeOff }
    testUI.testMetrics, testUI.positionMetrics = testMetrics, positionMetrics
    testUI.heightLabel = heightLabel
    testUI.positionToggle, testUI.samplePosition = bPositionToggle, bSamplePosition
    testUI.protoStatus = protoStatus
    testUI.assignButton, testUI.normalAction = bAssign, bNormalAction
    testUI.spinAction, testUI.positionAction = bSpinAction, bPositionAction
    testUI.releaseButton = bRelease
    testUI.bigStop = bigStop

    local function refreshTestPanel()
        local target = S.rec and selectedTarget() or nil
        local nearest = S.rec and nearestNpc() or nil
        if target then
            local hp, distance, vertical, age, full = targetMetrics(target)
            local hpDelta, deltaAge = targetHpDeltaText(target)
            local nearestText = ""
            if nearest and nearest.model ~= target.model then
                local nd = enemyDist(nearest)
                nearestText = string.format(" | ближайший: %s d=%s",
                    nearest.label, nd and string.format("%.1f", nd) or "?")
            end
            info.Text = string.format(
                "Цель: %s %s | dXZ=%s dy=%s r=%s hp=%sc\nHP change: %s (client; не обязательно наш удар) | sample_age=%s%s\nВраждебность не определяется.",
                target.label, target.kind,
                distance and string.format("%.1f", distance) or "?",
                vertical and string.format("%.1f", vertical) or "?",
                full and string.format("%.1f", full) or "?",
                hp and n(hp) or "?",
                hpDelta and (string.format("Δ%s (%.1fs)", hpDelta, deltaAge)) or "нет/не наблюдалось",
                string.format("%.1f", age or 0) .. "s",
                nearestText
            )
        else
            if not S.rec then
                info.Text = "Цель: запись не начата.\nВключите запись и проверьте NPC на полигоне."
            elseif trackedNpcCount() == 0 then
                if trackedPlayerCount() > 0 then
                    info.Text = "Цель: NPC не найдена; игроки не выбираются.\nВраждебность не определяется."
                else
                    info.Text = string.format(
                        "Цель: NPC не найдена в радиусе %d.\nПроверьте, что вы на полигоне и запись идёт.", RADIUS)
                end
            else
                info.Text = "Цель: NPC не найдена.\nВраждебность не определяется."
            end
        end

        local test = S.test
        if test.active then
            testMetrics.Text = string.format(
                "Идёт TEST mode=%s target=%s. Действия не автоматизируются.\nОкно: %s",
                test.mode, test.targetLabel, clockText(math.max(0, (os.clock() - (test.startAt or os.clock())) * 1000))
            )
        elseif test.lastSummary then
            testMetrics.Text = clean(test.lastSummary, 220)
        else
            testMetrics.Text = "Тест не запускался. Выберите режим и нажмите «Начать тест»."
        end

        local position = S.positionTest
        if position.active then
            local ptarget = position.targetModel and enemyByModel[position.targetModel] or nil
            local _, distance, vertical, _, full = targetMetrics(ptarget)
            local err = positionError(ptarget)
            positionMetrics.Text = string.format(
                "Позиция ВКЛ (%s). desired=%s dXZ=%s dy=%s r=%s err=%s\n%s",
                S.positionAction and "одиночный CFrame-тест" or "наблюдение",
                n(position.height),
                distance and string.format("%.1f", distance) or "?",
                vertical and string.format("%.1f", vertical) or "?",
                full and string.format("%.1f", full) or "?",
                err and string.format("%.1f", err) or "?",
                S.positionAction and "STOP не отменяет уже выполненное перемещение." or "Перемещение не выполняется."
            )
        elseif S.positionPreview then
            positionMetrics.Text = string.format(
                "PREVIEW: %.1f studs (лимит %d), height=%s.\nНажмите «Подтвердить» ещё раз; STOP не отменяет уже выполненное.",
                S.positionPreview.distance, POSITION_MOVE_LIMIT, n(S.positionPreview.height))
        elseif position.lastSummary then
            positionMetrics.Text = clean(position.lastSummary, 220)
        else
            positionMetrics.Text = "Позиционный тест выключен. Высота — только параметр наблюдения."
        end

        heightLabel.Text = "Высота: " .. n(position.height)
        local mode = test.mode or "none"
        bModeNormal.BackgroundColor3 = mode == "normal" and GREEN or PANEL2
        bModeSpin.BackgroundColor3 = mode == "spin" and GREEN or PANEL2
        bModeOff.BackgroundColor3 = mode == "none" and GRAY or PANEL2
        bStartTest.Active = not test.active
        bStopTest.Active = test.active
        bStartTest.BackgroundTransparency = test.active and 0.45 or 0
        bStopTest.BackgroundTransparency = test.active and 0 or 0.45
        bPositionToggle.Text = position.active and "Позиция: выкл" or "Позиция: вкл"
        bPositionToggle.BackgroundColor3 = position.active and RED or BLUE
        bSamplePosition.Active = position.active
        bSamplePosition.BackgroundTransparency = position.active and 0 or 0.45

        local backendName = S.inputBackend and S.inputBackend.name or ("none: " .. S.inputBackendWhy)
        local lastText = S.lastButton and S.lastButton.id or "нет"
        local assignedText = S.attackButton and S.attackButton.id or "не назначена"
        local targetText = target and target.label or "нет"
        local actionText = "off"
        if S.inputLock then actionText = "INPUT LOCK"
        elseif S.assignMode then actionText = "assign mode"
        elseif S.action then actionText = "1x " .. tostring(S.action.kind) .. " running"
        elseif S.positionAction then actionText = "1x position running"
        elseif S.positionPreview then actionText = "position preview"
        elseif test.active then actionText = "manual window"
        end
        local previewText = S.positionPreview and string.format("%.1f", S.positionPreview.distance) or "нет"
        protoStatus.Text = string.format(
            "Assigned: %s | Last: %s | Input: %s | Assign: %s\nTarget: %s | Lock: %s | Preview: %s\nAction: %s; B-ID локален, роль вручную.",
            assignedText, lastText, backendName, S.assignMode and "ON" or "off",
            targetText, S.inputLock and "LOCK" or "ok", previewText, actionText
        )
        bAssign.Text = S.assignMode and "Жду кнопку..." or "Режим: назначить"
        bAssign.BackgroundColor3 = S.assignMode and GREEN or ((S.rec and not S.inputLock) and BLUE or GRAY)
        bNormalAction.BackgroundColor3 = (S.attackButton and S.inputBackend and target
            and not S.inputLock and not S.assignMode) and GREEN or GRAY
        bSpinAction.BackgroundColor3 = (S.attackButton and S.inputBackend and S.inputBackend.hold and target
            and not S.inputLock and not S.assignMode) and BLUE or GRAY
        bPositionAction.Text = S.positionPreview and ("Подтвердить " .. string.format("%.0f", S.positionPreview.distance)) or "1 позиция"
        bPositionAction.BackgroundColor3 = (target and currentRoot and not S.inputLock and not S.assignMode)
            and (S.positionPreview and GREEN or BLUE) or GRAY
        bRelease.BackgroundColor3 = S.inputLock and RED or GRAY
        bigStop.BackgroundColor3 = (test.active or position.active or S.action or S.positionAction or S.positionPreview) and RED or GRAY
    end

    local function openTestPanel()
        panel.Visible = true
        refreshTestPanel()
    end
    local function hideTestPanel()
        panel.Visible = false
    end

    S.openTestPanel = openTestPanel
    S.hideTestPanel = hideTestPanel
    S.updateTestPanel = refreshTestPanel

    uiConn(closePanelButton.Activated:Connect(guard("test-close", hideTestPanel)))
    uiConn(U.testButton.Activated:Connect(guard("test-open", openTestPanel)))
    uiConn(bNear.Activated:Connect(guard("target-nearest", function()
        if not S.rec then notify("Сначала начните запись.", true); return end
        if S.test.active or S.positionTest.active then notify("Сначала остановите тест.", true); return end
        clearPositionPreview("target changed")
        local target = nearestNpc()
        if not target then
            notify("NPC не найдена в радиусе " .. RADIUS .. "; включите запись/проверьте полигон.", true)
            return
        end
        S.targetModel, S.targetLabel, S.targetKind = target.model, target.label, target.kind
        refreshTestPanel()
        notify("Цель: " .. target.label .. " (" .. target.kind .. "), враждебность не определена.")
    end)))
    uiConn(bNext.Activated:Connect(guard("target-next", function()
        if not S.rec then notify("Сначала начните запись.", true); return end
        if S.test.active or S.positionTest.active then notify("Сначала остановите тест.", true); return end
        clearPositionPreview("target changed")
        local target = nextNpc()
        if not target then
            notify("NPC не найдена в радиусе " .. RADIUS .. "; включите запись/проверьте полигон.", true)
            return
        end
        S.targetModel, S.targetLabel, S.targetKind = target.model, target.label, target.kind
        refreshTestPanel()
    end)))
    uiConn(bClearTarget.Activated:Connect(guard("target-clear", function()
        if S.test.active or S.positionTest.active then notify("Сначала остановите тест.", true); return end
        clearPositionPreview("target cleared")
        S.targetModel, S.targetLabel, S.targetKind = nil, "", ""
        refreshTestPanel()
    end)))
    uiConn(bModeNormal.Activated:Connect(guard("mode-normal", function()
        if S.test.active then notify("Сначала завершите тест.", true); return end
        S.test.mode = "normal"; refreshTestPanel()
    end)))
    uiConn(bModeSpin.Activated:Connect(guard("mode-spin", function()
        if S.test.active then notify("Сначала завершите тест.", true); return end
        S.test.mode = "spin"; refreshTestPanel()
    end)))
    uiConn(bModeOff.Activated:Connect(guard("mode-off", function()
        if S.test.active then notify("Сначала завершите тест.", true); return end
        S.test.mode = "none"; refreshTestPanel()
    end)))
    uiConn(bStartTest.Activated:Connect(guard("test-start", function()
        clearPositionPreview("manual test start")
        if startAttackTest(S.test.mode) then refreshTestPanel() end
    end)))
    uiConn(bStopTest.Activated:Connect(guard("test-stop", function()
        if stopAttackTest("manual stop") then refreshTestPanel() end
    end)))
    uiConn(bMinus5.Activated:Connect(guard("height-minus5", function()
        S.positionTest.height = math.clamp(S.positionTest.height - 5, 0, TEST_HEIGHT_MAX)
        clearPositionPreview("height changed")
        refreshTestPanel()
    end)))
    uiConn(bMinus1.Activated:Connect(guard("height-minus1", function()
        S.positionTest.height = math.clamp(S.positionTest.height - 1, 0, TEST_HEIGHT_MAX)
        clearPositionPreview("height changed")
        refreshTestPanel()
    end)))
    uiConn(bPlus1.Activated:Connect(guard("height-plus1", function()
        S.positionTest.height = math.clamp(S.positionTest.height + 1, 0, TEST_HEIGHT_MAX)
        clearPositionPreview("height changed")
        refreshTestPanel()
    end)))
    uiConn(bPlus5.Activated:Connect(guard("height-plus5", function()
        S.positionTest.height = math.clamp(S.positionTest.height + 5, 0, TEST_HEIGHT_MAX)
        clearPositionPreview("height changed")
        refreshTestPanel()
    end)))
    uiConn(bPositionToggle.Activated:Connect(guard("position-toggle", function()
        clearPositionPreview("position toggle")
        if S.positionTest.active then
            stopPositionTest("manual stop")
        else
            startPositionTest()
        end
        refreshTestPanel()
    end)))
    uiConn(bSamplePosition.Activated:Connect(guard("position-sample", function()
        samplePosition(); refreshTestPanel()
    end)))
    uiConn(bAssign.Activated:Connect(guard("assign-button", function()
        beginAssignMode()
    end)))
    uiConn(bRelease.Activated:Connect(guard("release-button", function()
        if S.inputLock then
            tryReleaseLock("manual retry")
        else
            notify("Блокировки отпускания нет.")
        end
        refreshTestPanel()
    end)))
    uiConn(bNormalAction.Activated:Connect(guard("single-normal", function()
        if not runSingleAttack("normal") then refreshTestPanel() end
    end)))
    uiConn(bSpinAction.Activated:Connect(guard("single-spin", function()
        if not runSingleAttack("spin") then refreshTestPanel() end
    end)))
    uiConn(bPositionAction.Activated:Connect(guard("single-position", function()
        if not runSinglePosition() then refreshTestPanel() end
    end)))
    uiConn(bigStop.Activated:Connect(guard("big-stop", function()
        stopAllTests("big STOP")
        refreshTestPanel()
    end)))
end
do
    local okTestUI, errTestUI = pcall(createTestPanel)
    if not okTestUI then recordError("test-panel", errTestUI) end
end

local function createPolygonPanel()
    local vw = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.X or 360
    local panelWidth = math.clamp(math.floor(vw * 0.90), 280, 340)
    local panelHeight = 360
    local viewport = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or Vector2.new(360, 640)
    local panelX = math.max(4, math.floor((viewport.X - panelWidth) / 2))
    local panelY = math.max(4, math.floor((viewport.Y - panelHeight) / 2))
    local panel = mk("Frame", {
        Name = "PolygonPanel", AnchorPoint = Vector2.new(0, 0),
        Position = UDim2.fromOffset(panelX, panelY), Size = UDim2.fromOffset(panelWidth, panelHeight),
        BackgroundColor3 = BG, BorderSizePixel = 0, Visible = false, Active = true,
        ClipsDescendants = true, ZIndex = 44,
    }, root)
    corner(panel, 12); stroke(panel, LINE, 1)
    U.rects[#U.rects + 1] = panel

    local title = mk("TextLabel", {
        Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 36),
        BackgroundColor3 = PANEL, BorderSizePixel = 0, Text = "  Полигон: тест атаки",
        TextColor3 = TEXT, TextSize = 15, Font = Enum.Font.SourceSansBold,
        TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 45,
    }, panel)
    local close = mk("TextButton", {
        Position = UDim2.new(1, -42, 0, 3), Size = UDim2.fromOffset(36, 30),
        BackgroundColor3 = GRAY, BorderSizePixel = 0, Text = "X", TextColor3 = TEXT,
        TextSize = 14, Font = Enum.Font.SourceSansBold, ZIndex = 46,
    }, panel)
    corner(close, 7)

    local status = mk("TextLabel", {
        Position = UDim2.fromOffset(10, 42), Size = UDim2.new(1, -20, 0, 66),
        BackgroundTransparency = 1, Text = "", TextColor3 = MUTED, TextSize = 9,
        Font = Enum.Font.SourceSans, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, ZIndex = 45,
    }, panel)
    local inner = panelWidth - 20
    local half = math.floor((inner - 8) / 2)
    local bInput = mk("TextButton", {
        Position = UDim2.fromOffset(10, 108), Size = UDim2.fromOffset(inner, 28),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, Text = "Input: ...",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bInput, 7)
    local bAssign = mk("TextButton", {
        Position = UDim2.fromOffset(10, 140), Size = UDim2.fromOffset(inner, 34),
        BackgroundColor3 = BLUE, BorderSizePixel = 0, Text = "Назначить атаку",
        TextColor3 = TEXT, TextSize = 14, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bAssign, 8)
    local bNormal = mk("TextButton", {
        Position = UDim2.fromOffset(10, 178), Size = UDim2.fromOffset(half, 40),
        BackgroundColor3 = GREEN, BorderSizePixel = 0, Text = "Тест обычной",
        TextColor3 = TEXT, TextSize = 13, Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 45,
    }, panel); corner(bNormal, 8)
    local bSpin = mk("TextButton", {
        Position = UDim2.fromOffset(10 + half + 8, 178), Size = UDim2.fromOffset(half, 40),
        BackgroundColor3 = BLUE, BorderSizePixel = 0, Text = "Тест Spin",
        TextColor3 = TEXT, TextSize = 13, Font = Enum.Font.SourceSansBold, TextWrapped = true, ZIndex = 45,
    }, panel); corner(bSpin, 8)
    local bCal = mk("TextButton", {
        Position = UDim2.fromOffset(10, 222), Size = UDim2.new(1, -20, 0, 32),
        BackgroundColor3 = PURPLE, BorderSizePixel = 0, Text = "Запомнить Spin: ручное удержание",
        TextColor3 = TEXT, TextSize = 12, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bCal, 8)
    local bMinus = mk("TextButton", {
        Position = UDim2.fromOffset(10, 258), Size = UDim2.fromOffset(half, 28),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, Text = "Hold −50",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bMinus, 7)
    local bPlus = mk("TextButton", {
        Position = UDim2.fromOffset(10 + half + 8, 258), Size = UDim2.fromOffset(half, 28),
        BackgroundColor3 = PANEL2, BorderSizePixel = 0, Text = "Hold +50",
        TextColor3 = TEXT, TextSize = 11, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bPlus, 7)
    local bStop = mk("TextButton", {
        Position = UDim2.fromOffset(10, 288), Size = UDim2.new(1, -20, 0, 34),
        BackgroundColor3 = RED, BorderSizePixel = 0, Text = "СТОП",
        TextColor3 = Color3.fromRGB(255, 255, 255), TextSize = 16, Font = Enum.Font.SourceSansBold, ZIndex = 45,
    }, panel); corner(bStop, 8)
    local note = mk("TextLabel", {
        Position = UDim2.fromOffset(10, 324), Size = UDim2.new(1, -20, 0, 32),
        BackgroundTransparency = 1,
        Text = "Ручная/Авто: B/E=InputBegan/Ended, M=Mouse, A=Act, Chg=Charge.",
        TextColor3 = MUTED, TextSize = 8, Font = Enum.Font.SourceSans,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, ZIndex = 45,
    }, panel)

    local function refreshPolygon()
        local inputName = S.inputBackend and S.inputBackend.name or "none"
        local buttonName = S.attackButton and S.attackButton.id or "не назначена"
        local recName = S.rec and "on" or "off"
        local lockName = S.inputLock and "INPUT LOCK" or "ok"
        local holdMs = math.clamp(math.floor((S.spinHoldMs or 700) + 0.5), SPIN_MIN_HOLD, SPIN_MAX_HOLD)
        local calText
        if S.calibration then
            calText = "ЖДУ UP (" .. tostring(S.calibration.buttonId) .. ")"
        elseif S.spinCalibrationError then
            calText = clean(S.spinCalibrationResult or "ошибка калибровки", 42)
        elseif S.spinCalibratedMs then
            calText = string.format("%dms (%s)", S.spinCalibratedMs, tostring(S.spinCalibratedFor or "?"))
        else
            calText = clean(S.spinCalibrationResult or "нет", 42)
        end
        local planText = S.lastSpinPlanned and (tostring(S.lastSpinPlanned) .. "ms") or "—"
        local factText = S.lastSpinActual and (tostring(S.lastSpinActual) .. "ms") or "—"
        local stageText = S.lastSpinStage or "—"
        local resultText = clean(S.lastSpinResult or "—", 58)
        local spinName = S.spinBackendName or "none"
        status.Text = string.format(
            "Input: %s | B: %s\nSpin: %s | Hold: %dms\nКалибр: %s\nАвто: план %s / факт %s\nИтог: %s\nStage: %s | Lock: %s | rec: %s",
            inputName, buttonName, spinName, holdMs, calText, planText, factText,
            resultText, stageText, lockName, recName
        )
        local manualProbe = S.manualProbe or S.lastManualProbe
        local autoProbe = S.autoProbe or S.lastAutoProbe
        local manualText = S.manualProbe and "идет" or (S.probeBrief and S.probeBrief(manualProbe) or "—")
        local autoText = S.autoProbe and "идет" or (S.probeBrief and S.probeBrief(autoProbe) or "—")
        note.Text = string.format("Ручная: %s\nАвто: %s\nIB/IE=Input M=Mouse A=Act Chg/Mov=Attr",
            manualText, autoText)
        bInput.Text = "Input: " .. inputName .. " (сменить)"
        bAssign.Text = S.assignMode and "Жду нажатие кнопки..." or "Назначить атаку"
        bAssign.BackgroundColor3 = S.assignMode and GREEN or BLUE
        local busy = S.poly or S.calibration or S.assignMode or S.inputLock
        bNormal.BackgroundColor3 = (S.inputBackend and S.attackButton and not busy) and GREEN or GRAY
        bSpin.BackgroundColor3 = (S.spinBackend and S.attackButton and not busy) and BLUE or GRAY
        bSpin.Text = string.format("Тест Spin\n%dms", holdMs)
        bCal.Text = S.calibration and "Жду down/up..." or "Запомнить Spin (ручной)"
        bCal.BackgroundColor3 = (not busy or S.calibration) and PURPLE or GRAY
        bMinus.BackgroundColor3 = (not busy) and PANEL2 or GRAY
        bPlus.BackgroundColor3 = (not busy) and PANEL2 or GRAY
        bStop.BackgroundColor3 = busy and RED or GRAY
    end

    local function open()
        panel.Visible = true
        refreshPolygon()
    end
    local function hide()
        panel.Visible = false
    end
    S.openPolygonPanel, S.hidePolygonPanel, S.updatePolygonPanel = open, hide, refreshPolygon
    if U.draggable then U.draggable(panel, title) end

    local function ensureRecording(fn)
        if S.rec then fn(); return end
        if type(S.startRecording) ~= "function" then
            notify("Запись недоступна; нажмите Start в главном окне.", true)
            return
        end
        S.startRecording()
        notify("Запись включена автоматически; тест запускается.")
        task.delay(0.35, function()
            if S.rec then fn() else notify("Запись не запустилась.", true) end
        end)
    end

    local function cycleInput()
        if S.inputLock or S.assignMode or S.calibration or S.poly or S.test.active or S.action or S.positionAction then
            notify("Нельзя менять Input во время действия/калибровки/INPUT LOCK.", true)
            return
        end
        local order = S.inputBackendOrder or {}
        if #order <= 1 then
            notify("Доступен только один способ ввода: " .. (S.inputBackendName or "none"))
            return
        end
        local index = 1
        for i, name in ipairs(order) do
            if name == S.inputBackendName then index = i break end
        end
        local nextName = order[(index % #order) + 1]
        S.inputBackendName = nextName
        S.inputBackend = S.inputBackends[nextName]
        caps.inputInjection = nextName
        say("SYS", "input selected=" .. nextName .. "; no_auto_fallback")
        notify("Input: " .. nextName .. " (выбран вручную).")
        refreshPolygon()
    end

    local function startSpinCalibration()
        local function failCalibration(message)
            S.spinCalibrationResult = "ошибка: " .. tostring(message)
            S.spinCalibrationError = true
            notify("Калибровка: " .. tostring(message), true)
            refreshPolygon()
        end
        if S.inputLock then notify("INPUT LOCK: сначала подтвердите отпускание.", true); return end
        if S.calibration then notify("Калибровка уже идёт: удержите и отпустите кнопку.", true); return end
        if S.assignMode then notify("Сначала завершите назначение кнопки.", true); return end
        if S.poly or S.test.active or S.action or S.positionTest.active or S.positionAction then
            notify("Сначала завершите активное действие/тест.", true); return
        end
        if not S.attackButton then failCalibration("кнопка атаки не назначена"); return end
        ensureRecording(function()
            local button = S.attackButton
            if not button then failCalibration("кнопка атаки не назначена"); return end
            local valid, why = validateAttackButton()
            if not valid then
                failCalibration("кнопка исчезла/устарела: " .. tostring(why) .. "; назначьте заново")
                return
            end
            S.calibration = {
                active = true, started = os.clock(), buttonId = button.id,
                buttonClass = button.class, x = button.x, y = button.y,
            }
            if S.newProbe then
                if S.manualProbe and S.finishProbe then
                    S.finishProbe(S.manualProbe, "replaced")
                end
                S.manualProbe = S.newProbe("manual")
                S.lastManualProbe = nil
            end
            S.spinCalibrationResult = "ожидание down/up " .. button.id
            S.spinCalibrationError = false
            say("CAL", string.format(
                "spin_calibration_start button=%s class=%s hold_mode=manual; timeout=%ds",
                button.id, button.class, SPIN_CAL_TIMEOUT))
            hide()
            U.setCollapsed(true)
            notify("Калибровка: удерживайте и отпустите " .. button.id .. ". Панель скрыта.")
        end)
    end

    local function adjustHold(delta)
        if S.calibration or S.poly or S.action or S.assignMode or S.inputLock then
            notify("Нельзя менять Hold во время действия/калибровки.", true); return
        end
        S.spinHoldMs = math.clamp((S.spinHoldMs or 700) + delta, SPIN_MIN_HOLD, SPIN_MAX_HOLD)
        refreshPolygon()
    end

    uiConn(close.Activated:Connect(guard("poly-close", hide)))
    uiConn(U.polyButton.Activated:Connect(guard("poly-open", open)))
    uiConn(bInput.Activated:Connect(guard("poly-input", cycleInput)))
    uiConn(bAssign.Activated:Connect(guard("poly-assign", function()
        if S.inputLock then notify("INPUT LOCK: сначала подтвердите отпускание.", true); return end
        if S.calibration then notify("Сначала завершите или дождитесь окончания калибровки.", true); return end
        ensureRecording(function() beginAssignMode() end)
    end)))
    uiConn(bNormal.Activated:Connect(guard("poly-normal", function()
        if S.inputLock then notify("INPUT LOCK: сначала подтвердите отпускание.", true); return end
        if S.calibration then notify("Сначала завершите калибровку Spin.", true); return end
        ensureRecording(function() runPolygonAttack("normal") end)
    end)))
    uiConn(bSpin.Activated:Connect(guard("poly-spin", function()
        if S.inputLock then notify("INPUT LOCK: сначала подтвердите отпускание.", true); return end
        if S.calibration then notify("Сначала завершите калибровку Spin.", true); return end
        ensureRecording(function() runPolygonAttack("spin") end)
    end)))
    uiConn(bCal.Activated:Connect(guard("poly-cal", startSpinCalibration)))
    uiConn(bMinus.Activated:Connect(guard("poly-hold-minus", function() adjustHold(-50) end)))
    uiConn(bPlus.Activated:Connect(guard("poly-hold-plus", function() adjustHold(50) end)))
    uiConn(bStop.Activated:Connect(guard("poly-stop", function()
        stopAllTests("polygon STOP")
        refreshPolygon()
    end)))
end
do
    local okPoly, errPoly = pcall(createPolygonPanel)
    if not okPoly then recordError("polygon-panel", errPoly) end
end
return {
    stopAllTests = stopAllTests,
    monitorTests = monitorTests,
    positionError = positionError,
    clearPositionPreview = clearPositionPreview,
    validateAttackButton = validateAttackButton,
    cancelSpinCalibration = cancelSpinCalibration,
}
end
local F = buildFeatures()

local function boot()
-- Lifecycle and UI wiring are kept in their own function so the main chunk
-- does not exceed Luau's local-register limit.
local clearArmed, closeArmed = 0, 0
local function closeDiagnostics()
    if S.closed then return end
    local stopOk = true
    if S.test.active or S.positionTest.active or S.action or S.positionAction
        or S.poly or S.calibration or S.inputLock or S.positionPreview or S.assignMode then
        stopOk = pcall(F.stopAllTests, "UI closed")
    end
    if not stopOk then
        closeArmed = 0
        U.bClose.Text = "Закрыть"
        say("SYS", "close aborted: stopAll failed")
        notify("Закрытие отменено: не удалось безопасно остановить активные действия.", true)
        return
    end
    if not resolveInputLockForClose() then
        closeArmed = 0
        U.bClose.Text = "Закрыть"
        say("SYS", "close aborted: input release not confirmed")
        notify("Закрытие отменено: отпускание ввода НЕ подтверждено. Нажмите «Повторить отпуск»; если не удаётся — перезапустите экзекьютор/игру.", true)
        return
    end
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
    if S.detachButtonProbe then S.detachButtonProbe() end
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
    S.test.active, S.positionTest.active = false, false
    S.test.mode = "none"
    S.test.lastSummary, S.positionTest.lastSummary = nil, nil
    S.targetModel, S.targetLabel, S.targetKind = nil, "", ""
    S.lastButton = nil
    -- attackButton is kept across recording restarts and validated before use.
    S.action, S.positionAction = nil, nil
    S.assignMode, S.assignUntil, S.positionPreview = false, nil, nil
    S.poly, S.polyResult = nil, "Полигон: тест не запускался."
    S.calibration = nil
    S.lastSpinPlanned, S.lastSpinActual, S.lastSpinStage, S.lastSpinResult = nil, nil, nil, nil
    S.lastNormalResult = nil
    S.manualProbe, S.autoProbe, S.lastManualProbe, S.lastAutoProbe = nil, nil, nil, nil
    S.features.normal, S.features.spin, S.features.blessing, S.features.hold = false, false, false, false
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
    if S.attachButtonProbe and S.attackButton and S.attackButton.button then
        S.attachButtonProbe(S.attackButton.button)
    end
    notify("Запись начата. Можно свернуть окно.")
end

local function stopRecording()
    if not S.rec then notify("Запись уже остановлена.", true); return end
    if S.test.active or S.positionTest.active or S.action or S.positionAction
        or S.poly or S.calibration or S.inputLock or S.positionPreview or S.assignMode then
        pcall(F.stopAllTests, "recording stopped")
    end
    local now = os.clock()
    local segment = S.segs[#S.segs]
    if segment and not segment.stop then segment.stop = now end
    say("SYS", string.format("=== REC STOP === segment=%s", clockText(segment and (now - segment.start) * 1000 or 0)))
    S.rec = false
    S.gen = S.gen + 1
    S.pending = false
    if S.detachButtonProbe then S.detachButtonProbe() end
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
    if S.test.active or S.positionTest.active or S.action or S.positionAction
        or S.poly or S.calibration or S.inputLock or S.positionPreview or S.assignMode then
        pcall(F.stopAllTests, "journal cleared")
    end
    S.test.lastSummary, S.positionTest.lastSummary = nil, nil
    S.polyResult = "Полигон: тест не запускался."
    S.lastSpinPlanned, S.lastSpinActual, S.lastSpinStage, S.lastSpinResult = nil, nil, nil, nil
    S.lastNormalResult = nil
    S.manualProbe, S.autoProbe, S.lastManualProbe, S.lastAutoProbe = nil, nil, nil, nil
    S.clipboardLargeSkips = 0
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

local function doClear()
    local now = os.clock()
    if now < clearArmed then
        clearArmed = 0
        U.bClear.Text = "Очистить"
        clearJournal()
    else
        clearArmed = now + 3
        U.bClear.Text = "Точно очистить?"
        notify("Нажмите «Очистить» ещё раз в течение 3 секунд.", true)
        task.delay(3, function()
            if not S.closed and os.clock() >= clearArmed then U.bClear.Text = "Очистить" end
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
        U.bClose.Text = "Точно закрыть?"
        notify("Закрытие сотрёт несохранённый журнал. Нажмите ещё раз.", true)
        task.delay(3, function()
            if not S.closed and os.clock() >= closeArmed then U.bClose.Text = "Закрыть" end
        end)
    end
end

local function copyReport()
    openViewer(buildReport(),
        "Просмотр отчёта. Автоматического копирования нет: используйте «Копировать стр.» или «В файл».")
end

local function showReport()
    openViewer(buildReport(), S.rec and "Снимок; запись продолжается." or "Снимок; запись остановлена.")
end

-- wire main buttons
uiConn(U.bStart.Activated:Connect(guard("start", function() if not S.rec then startRecording() end end)))
uiConn(U.bStop.Activated:Connect(guard("stop", function() if S.rec then stopRecording() end end)))
uiConn(U.bCopy.Activated:Connect(guard("copy", copyReport)))
uiConn(U.bShow.Activated:Connect(guard("show", showReport)))
uiConn(U.bClear.Activated:Connect(guard("clear", doClear)))
uiConn(U.bClose.Activated:Connect(guard("close", doClose)))
uiConn(U.remoteButton.Activated:Connect(guard("remote-toggle", toggleRemote)))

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
    F.monitorTests()
    local now = os.clock()
    if S.manualProbe and S.manualProbe.tailUntil and now >= S.manualProbe.tailUntil
        and S.finishProbe then
        S.finishProbe(S.manualProbe, S.manualProbe.tailReason or "manual_tail")
    end
    if S.assignMode and (S.inputLock or now > (S.assignUntil or 0)) then
        S.assignMode, S.assignUntil = false, nil
        notify("Режим назначения кнопки завершён/истёк. Назначьте заново.", true)
    end
    if S.calibration then
        local expired = now - (S.calibration.started or now) > SPIN_CAL_TIMEOUT
        local valid, why = true, ""
        if F.validateAttackButton then
            local ok, result, reason = pcall(F.validateAttackButton)
            if ok then valid, why = result, reason or "" end
        end
        if expired or not valid then
            local reason = expired and "timeout: нет отпускания" or ("кнопка исчезла/устарела: " .. tostring(why))
            F.cancelSpinCalibration(reason)
            if not S.closed then
                U.setCollapsed(false)
                if S.openPolygonPanel then pcall(S.openPolygonPanel) end
            end
        end
    end
    if S.positionPreview then
        local preview = S.positionPreview
        local target = preview.targetModel and enemyByModel[preview.targetModel] or nil
        if now - preview.at > POSITION_PREVIEW_TIMEOUT then
            F.clearPositionPreview("preview timeout")
            notify("Предпросмотр позиции истёк; перемещение не выполнено.", true)
        elseif not S.rec or S.targetModel ~= preview.targetModel
            or currentRoot ~= preview.root or currentHum ~= preview.hum
            or not currentHum or currentHum.Health <= 0 or S.deaths > preview.startDeaths
            or not target or target.kind ~= "npc" or not target.hum or target.hum.Health <= 0 then
            F.clearPositionPreview("target/character changed")
            notify("Цель/персонаж изменились; предпросмотр отменён, другой NPC не подставляется.", true)
        end
    end
    for input, session in pairs(touchSessions) do
        if now - session.start > 60 then touchSessions[input] = nil end
    end
    for input, session in pairs(keySessions) do
        if now - session.start > 60 then keySessions[input] = nil end
    end
    if S.notify and now < S.notifyAt then
        U.status.Text = (S.notifyBad and "! " or "> ") .. S.notify
        U.status.TextColor3 = S.notifyBad and Color3.fromRGB(255, 150, 150) or TEXT
    else
        local totalMs = 0
        for _, segment in ipairs(S.segs) do
            local stopAt = segment.stop or (S.rec and now) or nil
            if stopAt then totalMs = totalMs + (stopAt - segment.start) * 1000 end
        end
        local death = S.deaths > 0 and (" · смертей " .. S.deaths) or ""
        if S.rec then
            U.status.Text = string.format("● ЗАПИСЬ %s · событий %d/%d\nпропущено %d · ошибок %d%s",
                clockText(totalMs), S.count, CAP, skipTotal(), S.errCount, death)
            U.status.TextColor3 = Color3.fromRGB(155, 235, 170)
        else
            U.status.Text = string.format("■ ОСТАНОВЛЕНО · событий %d/%d\nпропущено %d · ошибок %d%s",
                S.count, CAP, skipTotal(), S.errCount, death)
            U.status.TextColor3 = MUTED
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
    local capsText = string.format("Аним:%s Ввод:%s R:%s Об:%s Б:%s",
        animState, inputState, remoteShortState(), trackState, clipState)
    local targetLine = targetLineText()
    if S.positionTest.active then
        local ptarget = S.positionTest.targetModel and enemyByModel[S.positionTest.targetModel] or nil
        if ptarget then
            local _, pd, pdy, _, pfull = targetMetrics(ptarget)
            local perr = F.positionError(ptarget)
            targetLine = string.format("POS %s d%s dy%s r%s H%s err%s",
                ptarget.label,
                pd and string.format("%.1f", pd) or "?",
                pdy and string.format("%.1f", pdy) or "?",
                pfull and string.format("%.1f", pfull) or "?",
                n(S.positionTest.height),
                perr and string.format("%.1f", perr) or "?")
        end
    end
    if S.test.active then
        capsText = capsText .. " · T:" .. S.test.mode
    end
    U.capsLabel.Text = targetLine .. "\n" .. capsText
    updateRemoteButton()
    if S.test.active or S.positionTest.active or S.action or S.positionAction or S.poly
        or S.calibration or S.inputLock or S.positionPreview or S.assignMode then
        U.mini.Text = "STOP"
        U.mini.BackgroundColor3 = RED
    elseif S.rec then
        U.mini.Text = "● REC"
        U.mini.BackgroundColor3 = Color3.fromRGB(130, 42, 42)
    else
        U.mini.Text = "DIAG"
        U.mini.BackgroundColor3 = BLUE
    end
    if S.testUI.panel and S.testUI.panel.Visible and S.updateTestPanel then
        pcall(S.updateTestPanel)
    end
    if S.updatePolygonPanel then pcall(S.updatePolygonPanel) end
    U.bStart.Active, U.bStop.Active = not S.rec, S.rec
end
S.startRecording = startRecording

task.spawn(function()
    while not S.closed do
        pcall(updateStatus)
        task.wait(0.5)
    end
end)

refreshButtons()
updateStatus()
notify("Диагностика готова. Нажмите «Начать запись».")
end
boot()
