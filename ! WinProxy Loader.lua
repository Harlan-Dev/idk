-- ==========================================
-- WINPROXY : Online Loader (Bothax Native)
-- ==========================================
-- Runs the latest WinProxy build straight from the update host, in memory.
-- The script itself is never saved to disk: no cache, no temp files. An internet connection is needed on every run
-- (the UID whitelist is on the same host, so an offline copy would not work anyway).

local LOADER_VERSION = 2
local MANIFEST_URL   = "https://raw.githubusercontent.com/Harlan-Dev/idk/main/winproxy.version"
local PAYLOAD_URL    = "https://raw.githubusercontent.com/Harlan-Dev/idk/main/winproxy.payload"

-- Files written by older loaders, removed once so they do not pile up
local OLD_FILES = {
    "WinProxy_Payload.cache", "WinProxy_Version.cache", "WinProxy_Download.tmp",
    "scripts/WinProxy_Payload.cache", "scripts/WinProxy_Version.cache", "scripts/WinProxy_Download.tmp",
}

-- ==========================================
-- LOADER : Helpers
-- ==========================================

-- sol2 exposes overloaded C++ functions (e.g. MakeRequest) as callable userdata,
-- so type(x) == "function" is not enough to detect an available API.
local function IsCallable(fn)
    local t = type(fn)
    if t == "function" then return true end
    if t == "userdata" or t == "table" then
        local okMeta, mt = pcall(getmetatable, fn)
        if okMeta and type(mt) == "table" and mt.__call ~= nil then return true end
        -- Some sol2 builds hide the metatable: treat bound userdata as callable
        return t == "userdata"
    end
    return false
end

local function LoaderLog(msg)
    pcall(LogToConsole, "`c[WinProxy Loader]: `w" .. tostring(msg))
end

local function ResolvePath(path)
    if IsCallable(GetAbsolutePath) then
        local ok, abs = pcall(GetAbsolutePath, path)
        if ok and type(abs) == "string" and abs ~= "" then return abs end
    end
    return path
end

local function RemoveOldFiles()
    if type(os) ~= "table" or not IsCallable(os.remove) then return end
    for _, rel in ipairs(OLD_FILES) do
        pcall(os.remove, ResolvePath(rel))
    end
end

-- Config of older builds lives in the scripts folder: move it to the Growtopia folder.
-- The "ConfigVersion=2" tag on the first line tells WinProxy the root file is the real config.
local CONFIG_NAME = "WinCommunity_Config.txt"
local CONFIG_TAG  = "ConfigVersion=2"

local function ReadFile(path)
    local okOpen, file = pcall(io.open, path, "rb")
    if not okOpen or not file then return nil end
    local okRead, data = pcall(function() return file:read("a") end)
    pcall(function() file:close() end)
    if okRead and type(data) == "string" then return data end
    return nil
end

local function MoveOldConfig()
    local oldPath  = ResolvePath("scripts/" .. CONFIG_NAME)
    local rootPath = ResolvePath(CONFIG_NAME)
    local oldData = ReadFile(oldPath)
    if not oldData or oldData == "" then return end

    -- Root already holds a config saved by the new WinProxy: it is newer, the old copy is not needed
    local rootData = ReadFile(rootPath)
    if rootData and rootData:sub(1, 64):find(CONFIG_TAG, 1, true) then
        if type(os) == "table" and IsCallable(os.remove) then pcall(os.remove, oldPath) end
        return
    end

    if not oldData:sub(1, 64):find(CONFIG_TAG, 1, true) then
        oldData = CONFIG_TAG .. "\n" .. oldData
    end
    local okOpen, file = pcall(io.open, rootPath, "wb")
    if not okOpen or not file then return end
    local okWrite = pcall(function() file:write(oldData) end)
    pcall(function() file:close() end)

    -- Remove the old copy only when the new one was written in full
    if okWrite and ReadFile(rootPath) == oldData then
        if type(os) == "table" and IsCallable(os.remove) then pcall(os.remove, oldPath) end
        LoaderLog("`2Config moved to the Growtopia folder.")
    end
end

local function HashText(text)
    if not IsCallable(sha256) or type(text) ~= "string" then return nil end
    local ok, h = pcall(sha256, text)
    if ok and type(h) == "string" then return h:lower() end
    return nil
end

-- GET request into memory through BotHax MakeRequest, with cache-busting.
-- Returns body string, or nil + error message.
local function HttpGet(url)
    if MakeRequest == nil then return nil, "MakeRequest is not available on this executor" end
    local sep = url:find("?", 1, true) and "&" or "?"
    local fullUrl = url .. sep .. "t=" .. tostring(os.time())

    local ok, resp = pcall(MakeRequest, fullUrl, "GET")
    if not ok then return nil, tostring(resp) end
    if type(resp) == "table" then
        if resp.error == true then return nil, tostring(resp.content or "request error") end
        local status = tonumber(resp.status) or 0
        if status ~= 0 and (status < 200 or status >= 300) then return nil, "HTTP " .. status end
        resp = resp.content or resp.body
    end
    if type(resp) ~= "string" or resp == "" then return nil, "empty response" end
    return resp
end

local function ParseManifest(text)
    local data = {}
    if type(text) ~= "string" then return data end
    for line in text:gmatch("[^\r\n]+") do
        local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key and value then data[key:lower()] = value end
    end
    return data
end

-- ==========================================
-- LOADER : Fetch
-- ==========================================

-- Returns the latest Base64 payload, or nil + reason
local function GetPayload()
    local manifestText, manifestErr = HttpGet(MANIFEST_URL)
    if not manifestText then
        return nil, "Cannot reach the WinProxy server (" .. tostring(manifestErr) .. "). Check your internet and try again."
    end

    local manifest = ParseManifest(manifestText)
    local remoteVersion = manifest.version or "?"
    local remoteHash = manifest.sha256 and manifest.sha256:lower() or nil

    local minLoader = tonumber(manifest.min_loader) or 0
    if minLoader > LOADER_VERSION then
        return nil, "This loader is outdated! Please download the newest WinProxy Loader."
    end

    local payload, payloadErr = HttpGet(PAYLOAD_URL)
    if not payload then
        return nil, "Download failed (" .. tostring(payloadErr) .. "). Try again."
    end
    payload = payload:gsub("%s+", "")

    local gotHash = HashText(payload)
    if remoteHash and gotHash and gotHash ~= remoteHash then
        return nil, "Downloaded build is incomplete (hash mismatch). Try again in a few minutes."
    end

    LoaderLog("`2Loaded version `e" .. remoteVersion)
    return payload, remoteVersion
end

-- ==========================================
-- LOADER : Execution
-- ==========================================

local function LoadProtectedProxy()
    if not IsCallable(DecodeFunction) or not IsCallable(b64decode) then
        LoaderLog("`4This script requires Bothax (Lua 5.4.8)!")
        return
    end

    pcall(RemoveOldFiles)
    pcall(MoveOldConfig)

    local payloadB64, payloadInfo = GetPayload()
    if not payloadB64 then
        LoaderLog("`4" .. tostring(payloadInfo))
        return
    end
    -- Shown in the WinProxy menu footer
    pcall(rawset, _G, "WINPROXY_VERSION", payloadInfo)

    local okB64, rawPayload = pcall(b64decode, payloadB64)
    if not okB64 or type(rawPayload) ~= "string" then
        LoaderLog("`4Failed to decode payload container.")
        return
    end

    local okDecode, mainFn, decodeErr = pcall(DecodeFunction, rawPayload)
    if not okDecode or not IsCallable(mainFn) then
        LoaderLog("`4Decode failed: " .. tostring(decodeErr or mainFn))
        return
    end

    local okRun, runErr = pcall(mainFn)
    if not okRun then
        LoaderLog("`4Runtime error: " .. tostring(runErr))
    end
end

-- On B'INTERNAL, MakeRequest is only exposed inside threads (RunThread),
-- so the whole fetch + load flow runs in a thread when available.
if IsCallable(RunThread) then
    RunThread(function()
        local okLoad, loadErr = pcall(LoadProtectedProxy)
        if not okLoad then
            LoaderLog("`4Loader error: " .. tostring(loadErr))
        end
    end)
else
    LoadProtectedProxy()
end
