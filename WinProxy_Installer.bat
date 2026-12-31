@echo off
setlocal EnableExtensions DisableDelayedExpansion
title WinProxy Auto-Installer ^| Win Community

rem Paths reach PowerShell through environment variables, so spaces or quotes in them cannot break the commands
set "WP_SELF=%~f0"
set "WP_ARGS=%*"
set "TARGET_DIR=%LOCALAPPDATA%\Growtopia\scripts"
if not exist "%TARGET_DIR%" mkdir "%TARGET_DIR%" >nul 2>&1

rem Ask for admin rights only when the scripts folder cannot be written
copy /y nul "%TARGET_DIR%\.perm_test" >nul 2>&1
if errorlevel 1 goto :needAdmin
del "%TARGET_DIR%\.perm_test" >nul 2>&1
goto :extract

:needAdmin
net session >nul 2>&1
if not errorlevel 1 goto :extract
powershell -NoProfile -ExecutionPolicy Bypass -Command "$a = @{ FilePath = $env:WP_SELF; Verb = 'RunAs' }; if ($env:WP_ARGS) { $a.ArgumentList = $env:WP_ARGS }; Start-Process @a"
exit /b

:extract
set "WP_PS=%TEMP%\WinProxyInstaller_%RANDOM%%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$lines = Get-Content -LiteralPath $env:WP_SELF; $index = [Array]::IndexOf($lines, ':__WINPROXY_POWERSHELL__'); if ($index -lt 0) { exit 1 }; $payload = $lines[($index + 1)..($lines.Length - 1)] -join [Environment]::NewLine; Set-Content -LiteralPath $env:WP_PS -Value $payload -Encoding UTF8"
if errorlevel 1 (
    echo [ERROR] Failed to extract installer payload.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%WP_PS%" %*
set "exitCode=%errorlevel%"

del "%WP_PS%" >nul 2>&1
exit /b %exitCode%

:__WINPROXY_POWERSHELL__
param(
    [string]$CommandArg = ""
)

$ErrorActionPreference = 'Stop'
# TLS 1.3 does not exist on older .NET builds: fall back to TLS 1.2 there
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

# ==================== CONFIGURATION ====================
$script:AppName     = "WINPROXY AUTO-INSTALLER"
$script:AppSubtitle = "WIN COMMUNITY // OFFICIAL CLOUD INSTALLER"
$script:Version     = "v2.8.0"

# Target download URLs from Harlan-Dev/idk
$script:RepoBaseUrl = "https://raw.githubusercontent.com/Harlan-Dev/idk/main"
$script:LoaderUrl   = "$script:RepoBaseUrl/!%20WinProxy%20Loader.lua"

function Get-GrowtopiaPath {
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    return (Join-Path $localAppData 'Growtopia')
}

function Get-ScriptsPath {
    $path = Join-Path (Get-GrowtopiaPath) 'scripts'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

function Get-BannerPath {
    $path = Join-Path (Join-Path (Get-GrowtopiaPath) 'interface') 'large'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

function Download-FileWithFallback {
    param(
        [string]$Url,
        [string]$DestinationPath
    )
    
    $lastError = ""
    
    # Method 1: curl.exe (--ssl-no-revoke handles Windows Schannel offline revocation issues)
    $curlPath = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($null -ne $curlPath) {
        try {
            & curl.exe -s -S -L --ssl-no-revoke "$Url" -o "$DestinationPath" 2>$null
            if ((Test-Path -LiteralPath $DestinationPath) -and ((Get-Item -LiteralPath $DestinationPath).Length -gt 0)) {
                return $true
            }
        }
        catch {
            $lastError = $_.Exception.Message
        }
    }
    
    # Method 2: Invoke-WebRequest
    try {
        Invoke-WebRequest -Uri $Url -OutFile $DestinationPath -UseBasicParsing -TimeoutSec 15 -Headers @{ "User-Agent" = "WinProxy-Installer/2.8" }
        if ((Test-Path -LiteralPath $DestinationPath) -and ((Get-Item -LiteralPath $DestinationPath).Length -gt 0)) {
            return $true
        }
    }
    catch {
        $lastError = $_.Exception.Message
    }
    
    # Method 3: System.Net.WebClient
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "Mozilla/5.0")
        $wc.DownloadFile($Url, $DestinationPath)
        $wc.Dispose()
        if ((Test-Path -LiteralPath $DestinationPath) -and ((Get-Item -LiteralPath $DestinationPath).Length -gt 0)) {
            return $true
        }
    }
    catch {
        $lastError = $_.Exception.Message
    }
    
    throw ("Failed to download file from: {0}. Error: {1}" -f $Url, $lastError)
}

function Draw-Header {
    param([string]$StatusBadge = "ONLINE")
    
    try {
        [Console]::BackgroundColor = [ConsoleColor]::Black
        [Console]::ForegroundColor = [ConsoleColor]::Gray
    } catch {}
    
    Clear-Host
    Write-Host ""
    Write-Host "  ================================================================" -ForegroundColor DarkCyan
    Write-Host "   __          ___       _____                   " -ForegroundColor Cyan
    Write-Host "   \ \        / (_)     |  __ \                  " -ForegroundColor Cyan
    Write-Host "    \ \  /\  / / _ _ __ | |__) | __ _____  ___   " -ForegroundColor Cyan
    Write-Host "     \ \/  \/ / | | '_ \|  ___/ '__/ _ \ \/ / | | | " -ForegroundColor Cyan
    Write-Host "      \  /\  /  | | | | | |   | | | (_) >  <| |_| | " -ForegroundColor Cyan
    Write-Host "       \/  \/   |_|_| |_|_|   |_|  \___/_/\_\\__, | " -ForegroundColor Cyan
    Write-Host "                                              __/ | " -ForegroundColor Cyan
    Write-Host "                                             |___/  " -ForegroundColor Cyan
    Write-Host "          WIN COMMUNITY // OFFICIAL                 " -ForegroundColor Green
    Write-Host "  ================================================================" -ForegroundColor DarkCyan
    Write-Host ("   SYSTEM STATUS : [{0}]     VERSION : {1}" -f $StatusBadge, $script:Version) -ForegroundColor DarkGreen
    Write-Host "  ================================================================" -ForegroundColor DarkCyan
    Write-Host ""
}

function Start-DirectInstall {
    Draw-Header -StatusBadge "INSTALLING"
    
    $rootPath   = Get-ScriptsPath
    $fileLoader = Join-Path $rootPath '! WinProxy Loader.lua'
    
    Write-Host "  [+] Starting 1-Click WinProxy Installation..." -ForegroundColor Cyan
    Write-Host ("      Target Path: {0}" -f $rootPath) -ForegroundColor DarkGray
    Write-Host ""
    
    # 1. Directories verification
    Write-Host "  [1/2] Verifying Growtopia directories: [OK]" -ForegroundColor Green
    
    # 2. Download Protected Loader Script
    Write-Host "  [2/2] Downloading '! WinProxy Loader.lua'..." -ForegroundColor Yellow
    try {
        $null = Download-FileWithFallback -Url $script:LoaderUrl -DestinationPath $fileLoader
        $size = (Get-Item -LiteralPath $fileLoader).Length
        Write-Host ("        Downloaded successfully! ({0} bytes)" -f $size) -ForegroundColor Green
    }
    catch {
        Write-Host ("        [FAILED] " + $_.Exception.Message) -ForegroundColor Red
        Write-Host "`n  Installation aborted due to an error." -ForegroundColor Red
        Write-Host "  Press any key to exit..." -ForegroundColor DarkGray
        try { [void][Console]::ReadKey($true) } catch {}
        exit 1
    }

    Write-Host ""
    Write-Host "  ================================================================" -ForegroundColor Green
    Write-Host "   [SUCCESS] WINPROXY INSTALLED / UPDATED SUCCESSFULLY!" -ForegroundColor Green
    Write-Host "  ================================================================" -ForegroundColor Green
    Write-Host "   Installed Files in Growtopia:" -ForegroundColor Cyan
    Write-Host ("    * {0}" -f (Split-Path -Leaf $fileLoader)) -ForegroundColor White
    Write-Host "   Config & banner are created by the script itself in the Growtopia folder." -ForegroundColor Gray
    Write-Host ""
    Write-Host "   AUTO-UPDATE:" -ForegroundColor Yellow
    Write-Host "    The loader downloads the latest WinProxy build every time you run it." -ForegroundColor Gray
    Write-Host "    You do NOT need to run this installer again for script updates." -ForegroundColor Gray
    Write-Host ""
    Write-Host "   HOW TO RUN IN GROWTOPIA:" -ForegroundColor Yellow
    Write-Host "    1. Open Growtopia and your BotHax executor." -ForegroundColor Gray
    Write-Host "    2. Open your BotHax Script tab." -ForegroundColor Gray
    Write-Host "    3. Select and execute: '! WinProxy Loader.lua'" -ForegroundColor Cyan
    Write-Host "  ================================================================" -ForegroundColor Green
    Write-Host ""
    
    try { [Console]::Beep(1000, 200) } catch {}
    
    # If not silent / redirected, wait for key
    if ($CommandArg -ne "/silent" -and -not [Console]::IsInputRedirected) {
        Write-Host "  Press any key to exit..." -ForegroundColor DarkGray
        try {
            [void][Console]::ReadKey($true)
        } catch {}
    }
}

Start-DirectInstall