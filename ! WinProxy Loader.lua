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

local function LoaderLog(msg)
    pcall(LogToConsole, "`c[WinProxy Loader]: `w" .. tostring(msg))
end

local function ResolvePath(path)
    if type(GetAbsolutePath) == "function" then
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
    if type(sha256) ~= "function" or type(text) ~= "string" then return nil end
    local ok, h = pcall(sha256, text)
    if ok and type(h) == "string" then return h:lower() end
    return nil
end

-- GET request with cache-busting. Returns body string, or nil + error message.
local function HttpGet(url)
    if type(MakeRequest) ~= "function" then return nil, "MakeRequest is not available" end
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
    if type(DecodeFunction) ~= "function" or type(b64decode) ~= "function" then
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
    if not okDecode or type(mainFn) ~= "function" then
        LoaderLog("`4Decode failed: " .. tostring(decodeErr or mainFn))
        return
    end

    local okRun, runErr = pcall(mainFn)
    if not okRun then
        LoaderLog("`4Runtime error: " .. tostring(runErr))
    end
end

LoadProtectedProxy()
