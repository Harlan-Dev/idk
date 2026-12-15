-- ==========================================
-- WINPROXY : Auto-Update Loader (Bothax Native)
-- ==========================================

local LOADER_VERSION = 1
local MANIFEST_URL   = "https://raw.githubusercontent.com/Harlan-Dev/idk/main/winproxy.version"
local PAYLOAD_URL    = "https://raw.githubusercontent.com/Harlan-Dev/idk/main/winproxy.payload"
local CACHE_PAYLOAD  = "scripts/WinProxy_Payload.cache"
local CACHE_VERSION  = "scripts/WinProxy_Version.cache"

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

local function ReadCache(path)
    local okOpen, file = pcall(io.open, ResolvePath(path), "rb")
    if not okOpen or not file then return nil end
    local okRead, data = pcall(function() return file:read("a") end)
    pcall(function() file:close() end)
    if okRead and type(data) == "string" and data ~= "" then return data end
    return nil
end

local function WriteCache(path, data)
    local okOpen, file = pcall(io.open, ResolvePath(path), "wb")
    if not okOpen or not file then return false end
    local okWrite = pcall(function() file:write(data) end)
    pcall(function() file:close() end)
    return okWrite
end

local function Trim(s)
    if type(s) ~= "string" then return nil end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function HashText(text)
    if not IsCallable(sha256) or type(text) ~= "string" then return nil end
    local ok, h = pcall(sha256, text)
    if ok and type(h) == "string" then return h:lower() end
    return nil
end

-- Method 1: BotHax MakeRequest (not available on every B'INTERNAL build)
local function HttpGetMakeRequest(fullUrl)
    local requestFn = MakeRequest
    if requestFn == nil then return nil, "MakeRequest is not available" end
    local ok, resp = pcall(requestFn, fullUrl, "GET")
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

-- Method 2: Windows curl.exe through io.popen (built into Windows 10 1803+ / Windows 11)
local CURL_TEMP_FILE = "scripts/WinProxy_Download.tmp"

local function HttpGetCurl(fullUrl)
    if type(io) ~= "table" or not IsCallable(io.popen) then
        return nil, "io.popen is not available"
    end
    local tempPath = ResolvePath(CURL_TEMP_FILE)
    pcall(os.remove, tempPath)

    -- Strip quotes so the URL/path can never break out of the command string
    local safeUrl = tostring(fullUrl):gsub('"', "")
    local safePath = tostring(tempPath):gsub('"', "")
    local cmd = 'curl.exe -s -S -L --fail --ssl-no-revoke --max-time 30 -o "' .. safePath .. '" "' .. safeUrl .. '" 2>&1'

    local okOpen, pipe = pcall(io.popen, cmd, "r")
    if not okOpen or not pipe then return nil, "failed to start curl.exe" end
    local okRead, output = pcall(function() return pipe:read("a") end)
    local okClose, closeOk, _, exitCode = pcall(function() return pipe:close() end)

    local body = ReadCache(CURL_TEMP_FILE)
    pcall(os.remove, tempPath)

    if okClose and closeOk == nil and exitCode ~= nil and exitCode ~= 0 then
        local errText = (okRead and type(output) == "string" and output ~= "") and output:gsub("%s+$", "") or ("exit code " .. tostring(exitCode))
        return nil, "curl: " .. errText
    end
    if type(body) ~= "string" or body == "" then
        local errText = (okRead and type(output) == "string" and output ~= "") and output:gsub("%s+$", "") or "empty response"
        return nil, "curl: " .. errText
    end
    return body
end

-- GET request with cache-busting. Tries MakeRequest first, then curl.exe.
-- Returns body string, or nil + error message.
local function HttpGet(url)
    local sep = url:find("?", 1, true) and "&" or "?"
    local fullUrl = url .. sep .. "t=" .. tostring(os.time())

    local body, errMake = HttpGetMakeRequest(fullUrl)
    if body then return body end

    local bodyCurl, errCurl = HttpGetCurl(fullUrl)
    if bodyCurl then return bodyCurl end

    return nil, tostring(errMake) .. " / " .. tostring(errCurl)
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
-- LOADER : Update Check
-- ==========================================

-- Returns the Base64 payload (latest when possible, cached as fallback), or nil + reason
local function GetPayload()
    local cachedPayload = ReadCache(CACHE_PAYLOAD)
    local cachedVersion = Trim(ReadCache(CACHE_VERSION)) or "none"

    local function UseCache(reason)
        if cachedPayload then
            LoaderLog("`9" .. reason .. " `wUsing cached build `e" .. cachedVersion)
            return cachedPayload
        end
        return nil, reason .. " No cached build available."
    end

    local manifestText, manifestErr = HttpGet(MANIFEST_URL)
    if not manifestText then
        return UseCache("Update server unreachable (" .. tostring(manifestErr) .. ").")
    end

    local manifest = ParseManifest(manifestText)
    local remoteVersion = manifest.version
    local remoteHash = manifest.sha256 and manifest.sha256:lower() or nil
    if not remoteVersion or not remoteHash then
        return UseCache("Invalid update manifest.")
    end

    local minLoader = tonumber(manifest.min_loader) or 0
    if minLoader > LOADER_VERSION then
        return nil, "This loader is outdated! Please download the newest WinProxy Loader."
    end

    if cachedPayload and cachedVersion == remoteVersion and HashText(cachedPayload) == remoteHash then
        LoaderLog("`2Up to date `w(version `e" .. remoteVersion .. "`w)")
        return cachedPayload
    end

    LoaderLog("`9Downloading update `e" .. remoteVersion .. "`9...")
    local payload, payloadErr = HttpGet(PAYLOAD_URL)
    if not payload then
        return UseCache("Download failed (" .. tostring(payloadErr) .. ").")
    end
    payload = payload:gsub("%s+", "")

    local gotHash = HashText(payload)
    if gotHash and gotHash ~= remoteHash then
        return UseCache("Downloaded file is corrupted (hash mismatch).")
    end

    if WriteCache(CACHE_PAYLOAD, payload) then
        WriteCache(CACHE_VERSION, remoteVersion)
    else
        LoaderLog("`4Could not save cache file. `wUpdate will be downloaded again next time.")
    end
    LoaderLog("`2Updated to version `e" .. remoteVersion)
    return payload
end

-- ==========================================
-- LOADER : Execution
-- ==========================================

local function LoadProtectedProxy()
    if not IsCallable(DecodeFunction) or not IsCallable(b64decode) then
        LoaderLog("`4This script requires Bothax (Lua 5.4.8)!")
        return
    end

    local payloadB64, payloadErr = GetPayload()
    if not payloadB64 then
        LoaderLog("`4" .. tostring(payloadErr))
        return
    end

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
-- so the whole update + load flow runs in a thread when available.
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
