#Requires -RunAsAdministrator
# CenterState CEO - Surface Go 2 Student Cleanup Script
# Run as P2A (local admin) between student sessions.
# Clears browsing data, resets Chrome/Edge, wipes user folders,
# cleans the desktop, and disconnects any Microsoft account tied to P2A.

[CmdletBinding()]
param(
    [string]$TargetUser = 'P2A'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

$LogFile = "C:\Scripts\StudentCleanup_$(Get-Date -f 'yyyyMMdd_HHmmss').log"
if (-not (Test-Path 'C:\Scripts')) { New-Item -ItemType Directory -Path 'C:\Scripts' | Out-Null }

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $entry = "[$(Get-Date -f 'HH:mm:ss')] [$Level] $Message"
    Write-Host $entry
    Add-Content -Path $LogFile -Value $entry -ErrorAction SilentlyContinue
}

function Stop-AppIfRunning {
    param([string[]]$Names)
    foreach ($name in $Names) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 2
}

# ---------------------------------------------------------------------------
# Resolve the target user's profile path
# ---------------------------------------------------------------------------
$userProfile = "C:\Users\$TargetUser"
if (-not (Test-Path $userProfile)) {
    Write-Log "Profile path $userProfile not found. Exiting." 'ERROR'
    exit 1
}

Write-Log "=== Student Cleanup Starting for user: $TargetUser ==="

# ===========================================================================
# 1. SIGN OUT OF ONEDRIVE
# ===========================================================================
Write-Log "--- Signing out of OneDrive ---"

$oneDrivePaths = @(
    "$userProfile\AppData\Local\Microsoft\OneDrive\OneDrive.exe",
    "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe",
    "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe"
)

Stop-AppIfRunning 'OneDrive'
# Note: OneDrive cannot be launched as Administrator, so we skip /signout
# and rely entirely on wiping its settings and credentials below.

# Wipe OneDrive sync settings so it can't auto-reconnect
$oneDriveSettingsPaths = @(
    "$userProfile\AppData\Local\Microsoft\OneDrive\settings",
    "$userProfile\AppData\Local\Microsoft\OneDrive\logs"
)
foreach ($p in $oneDriveSettingsPaths) {
    if (Test-Path $p) {
        Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Removed OneDrive folder: $p"
    }
}

# ===========================================================================
# 2. SIGN OUT OF MICROSOFT 365 APPS (Office, Teams, etc.)
# ===========================================================================
Write-Log "--- Clearing Microsoft 365 / Office credentials ---"

Stop-AppIfRunning 'Teams','ms-teams','Outlook','OUTLOOK','WINWORD','EXCEL','POWERPNT','ONENOTE','MSACCESS','lync'

# Office identity registry keys (applies to Office 2016 / 2019 / M365)
$officeIdentityPaths = @(
    "HKCU:\Software\Microsoft\Office\16.0\Common\Identity\Identities",
    "HKCU:\Software\Microsoft\Office\16.0\Common\Identity\Profiles",
    "HKCU:\Software\Microsoft\Office\16.0\Common\Internet\WebServiceCache",
    "HKCU:\Software\Microsoft\Office\16.0\Common\ServicesManagerCache",
    "HKCU:\Software\Microsoft\Office\16.0\Outlook\Profiles",
    "HKCU:\Software\Microsoft\Office\15.0\Common\Identity\Identities",
    "HKCU:\Software\Microsoft\Office\15.0\Common\Identity\Profiles"
)
foreach ($regPath in $officeIdentityPaths) {
    if (Test-Path $regPath) {
        Remove-Item $regPath -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Cleared registry: $regPath"
    }
}

# Remove Office token cache files
$officeCacheDir = "$userProfile\AppData\Local\Microsoft\Office\16.0\Wef"
if (Test-Path $officeCacheDir) {
    Remove-Item $officeCacheDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "Cleared Office WEF cache"
}

# Clear Teams local app data (classic Teams)
$teamsPaths = @(
    "$userProfile\AppData\Roaming\Microsoft\Teams",
    "$userProfile\AppData\Local\Microsoft\Teams",
    "$userProfile\AppData\Local\Packages\MSTeams_8wekyb3d8bbwe\LocalCache"
)
foreach ($tp in $teamsPaths) {
    if (Test-Path $tp) {
        Remove-Item $tp -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Cleared Teams data: $tp"
    }
}

# ===========================================================================
# 3. DISCONNECT MICROSOFT ACCOUNT FROM LOCAL P2A WINDOWS ACCOUNT
# ===========================================================================
Write-Log "--- Removing Microsoft account association from local P2A account ---"

# Remove all Microsoft account entries from Windows Credential Manager
Write-Log "Scanning Credential Manager for Microsoft account entries..."
$credOutput = cmdkey /list 2>&1
$credLines  = $credOutput | Select-String -Pattern 'Target:' | ForEach-Object { $_.Line.Trim() }

foreach ($line in $credLines) {
    $target = ($line -replace 'Target:\s*', '').Trim()
    if ($target -match 'MicrosoftOffice|MicrosoftAccount|microsoft\.com|live\.com|outlook\.com|office365|sharepoint|OneDrive') {
        cmdkey /delete:"$target" 2>&1 | Out-Null
        Write-Log "Removed credential: $target"
    }
}

# Remove Windows Live / MSA tokens from registry
$msaRegPaths = @(
    "HKCU:\Software\Microsoft\IdentityStore",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\SessionData",
    "HKCU:\Software\Microsoft\Windows NT\CurrentVersion\WorkplaceJoin",
    "HKCU:\Software\Microsoft\Accounts"
)
foreach ($regPath in $msaRegPaths) {
    if (Test-Path $regPath) {
        Remove-Item $regPath -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Cleared MSA registry path: $regPath"
    }
}

# Remove the "connected account" link stored under the profile SID
# This is what ties a Microsoft account to a local Windows login
try {
    $userSID = (Get-LocalUser -Name $TargetUser).SID.Value
    $connectedAccountKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$userSID"
    if (Test-Path $connectedAccountKey) {
        $connProp = Get-ItemProperty $connectedAccountKey -Name 'ConnectedIdentity' -ErrorAction SilentlyContinue
        if ($connProp) {
            Remove-ItemProperty $connectedAccountKey -Name 'ConnectedIdentity' -Force -ErrorAction SilentlyContinue
            Write-Log "Removed ConnectedIdentity from profile registry for SID $userSID"
        } else {
            Write-Log "No ConnectedIdentity found in profile registry (already local-only)."
        }
    }
} catch {
    Write-Log "Could not query local user SID: $_" 'WARN'
}

# Remove Azure AD / work-school account join artifacts (dsregcmd)
$dsregStatus = dsregcmd /status 2>&1
if ($dsregStatus -match 'WorkplaceJoined\s*:\s*YES') {
    Write-Log "Workplace-joined device detected - running dsregcmd /leave"
    dsregcmd /leave 2>&1 | Out-Null
}

# ===========================================================================
# 4. RESET GOOGLE CHROME - full profile wipe
# ===========================================================================
Write-Log "--- Resetting Google Chrome ---"

# Kill Chrome and wait until all processes are confirmed dead
$chromeRetry = 0
do {
    Stop-Process -Name 'chrome' -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    $chromeRetry++
} while ((Get-Process -Name 'chrome' -ErrorAction SilentlyContinue) -and $chromeRetry -lt 10)

if (Get-Process -Name 'chrome' -ErrorAction SilentlyContinue) {
    Write-Log "WARNING: Chrome could not be fully stopped after $chromeRetry attempts." 'WARN'
} else {
    Write-Log "Chrome confirmed stopped."
}

$chromeUserData = "$userProfile\AppData\Local\Google\Chrome\User Data"
if (Test-Path $chromeUserData) {
    # Delete every profile folder (Default, Profile 1, Profile 2, etc.)
    Get-ChildItem $chromeUserData -Directory | Where-Object {
        $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$'
    } | ForEach-Object {
        Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Chrome: deleted profile folder $($_.Name)"
    }

    # Also wipe shared cache folders outside the profile
    foreach ($folder in @('GrShaderCache','ShaderCache','Crashpad','GraphiteDawnCache')) {
        $p = Join-Path $chromeUserData $folder
        if (Test-Path $p) {
            Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "Chrome: deleted $folder"
        }
    }

    # Reset Local State so no accounts or profile list survive
    $chromeLocalState = Join-Path $chromeUserData 'Local State'
    if (Test-Path $chromeLocalState) {
        Remove-Item $chromeLocalState -Force -ErrorAction SilentlyContinue
        Write-Log "Chrome: deleted Local State"
    }

    Write-Log "Chrome reset complete."
} else {
    Write-Log "Chrome user data not found at $chromeUserData - skipping."
}

# ===========================================================================
# 5. RESET MICROSOFT EDGE - full profile wipe
# ===========================================================================
Write-Log "--- Resetting Microsoft Edge ---"

# Kill Edge and wait until all processes are confirmed dead
$edgeRetry = 0
do {
    Stop-Process -Name 'msedge' -Force -ErrorAction SilentlyContinue
    Stop-Process -Name 'MicrosoftEdge' -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    $edgeRetry++
} while ((Get-Process -Name 'msedge' -ErrorAction SilentlyContinue) -and $edgeRetry -lt 10)

if (Get-Process -Name 'msedge' -ErrorAction SilentlyContinue) {
    Write-Log "WARNING: Edge could not be fully stopped after $edgeRetry attempts." 'WARN'
} else {
    Write-Log "Edge confirmed stopped."
}

$edgeUserData = "$userProfile\AppData\Local\Microsoft\Edge\User Data"
if (Test-Path $edgeUserData) {
    # Delete every profile folder (Default, Profile 1, Profile 2, etc.)
    Get-ChildItem $edgeUserData -Directory | Where-Object {
        $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$'
    } | ForEach-Object {
        Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Edge: deleted profile folder $($_.Name)"
    }

    # Also wipe shared cache folders outside the profile
    foreach ($folder in @('GrShaderCache','ShaderCache','Crashpad','GraphiteDawnCache')) {
        $p = Join-Path $edgeUserData $folder
        if (Test-Path $p) {
            Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "Edge: deleted $folder"
        }
    }

    # Reset Local State so no accounts or profile list survive
    $edgeLocalState = Join-Path $edgeUserData 'Local State'
    if (Test-Path $edgeLocalState) {
        Remove-Item $edgeLocalState -Force -ErrorAction SilentlyContinue
        Write-Log "Edge: deleted Local State"
    }

    Write-Log "Edge reset complete."
} else {
    Write-Log "Edge user data not found at $edgeUserData - skipping."
}

# ===========================================================================
# 6. CLEAN THE DESKTOP
# Keep: Google Chrome shortcut, Microsoft Edge shortcut, Recycle Bin
# ===========================================================================
Write-Log "--- Cleaning Desktop ---"

# Shortcuts to preserve (by partial name, case-insensitive)
$keepPatterns = @('Google Chrome', 'Microsoft Edge', 'desktop.ini')

$desktopPaths = @(
    "$userProfile\Desktop",
    'C:\Users\Public\Desktop'
)

foreach ($desktopPath in $desktopPaths) {
    if (-not (Test-Path $desktopPath)) { continue }
    Get-ChildItem $desktopPath -Force | Where-Object {
        $name = $_.Name
        # Keep the item if it matches any keep pattern
        $keep = $false
        foreach ($pattern in $keepPatterns) {
            if ($name -like "*$pattern*") { $keep = $true; break }
        }
        -not $keep
    } | ForEach-Object {
        Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Desktop: removed $($_.Name)"
    }
}

# ===========================================================================
# 7. WIPE USER DATA FOLDERS
# ===========================================================================
Write-Log "--- Wiping user data folders ---"

$foldersToWipe = @(
    "$userProfile\Documents",
    "$userProfile\Downloads",
    "$userProfile\Videos",
    "$userProfile\Pictures",
    "$userProfile\Music",
    "$userProfile\AppData\Local\Temp"
)

foreach ($folder in $foldersToWipe) {
    if (Test-Path $folder) {
        Get-ChildItem $folder -Force -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Log "Wiped contents of: $folder"
    }
}

# Empty the Recycle Bin
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    Write-Log "Recycle Bin emptied."
} catch {
    Write-Log "Could not empty Recycle Bin (non-fatal): $_" 'WARN'
}

# ===========================================================================
# 8. CLEAR WINDOWS EXPLORER RECENT FILES / QUICK ACCESS HISTORY
# ===========================================================================
Write-Log "--- Clearing recent files and Quick Access history ---"

$recentPaths = @(
    "$userProfile\AppData\Roaming\Microsoft\Windows\Recent",
    "$userProfile\AppData\Roaming\Microsoft\Windows\Recent\AutomaticDestinations",
    "$userProfile\AppData\Roaming\Microsoft\Windows\Recent\CustomDestinations"
)
foreach ($p in $recentPaths) {
    if (Test-Path $p) {
        Get-ChildItem $p -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Cleared: $p"
    }
}

# ===========================================================================
# 9. WIFI - FORGET ALL NETWORKS EXCEPT "ONRAMP - Pathways", ENSURE AUTO-CONNECT
# ===========================================================================
Write-Log "--- Configuring WiFi ---"

$targetSSID = 'ON-RAMP - Pathways'
$targetKey  = 'P@thW@ys@ONRAMP!'

# Forget every saved WiFi profile
$allProfiles = (netsh wlan show profiles) -match '^\s*All User Profile\s*:' |
    ForEach-Object { ($_ -split ':\s*', 2)[1].Trim() }

Write-Log "Found WiFi profiles: $($allProfiles -join ', ')"

foreach ($profile in $allProfiles) {
    netsh wlan delete profile name="$profile" | Out-Null
    Write-Log "Removed WiFi profile: $profile"
}

# Write the Pathways profile XML and import it (includes passkey and auto-connect)
$wifiXml = @"
<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
    <name>$targetSSID</name>
    <SSIDConfig>
        <SSID>
            <name>$targetSSID</name>
        </SSID>
        <nonBroadcast>false</nonBroadcast>
    </SSIDConfig>
    <connectionType>ESS</connectionType>
    <connectionMode>auto</connectionMode>
    <MSM>
        <security>
            <authEncryption>
                <authentication>WPA2PSK</authentication>
                <encryption>AES</encryption>
                <useOneX>false</useOneX>
            </authEncryption>
            <sharedKey>
                <keyType>passPhrase</keyType>
                <protected>false</protected>
                <keyMaterial>$targetKey</keyMaterial>
            </sharedKey>
        </security>
    </MSM>
</WLANProfile>
"@

$xmlPath = "$env:TEMP\pathways_wifi.xml"
$wifiXml | Set-Content -Path $xmlPath -Encoding UTF8

# Detect the WiFi interface name so all netsh calls target it explicitly
$wifiInterface = (netsh wlan show interfaces) -match '^\s*Name\s*:' |
    ForEach-Object { ($_ -split ':\s*', 2)[1].Trim() } |
    Select-Object -First 1
Write-Log "WiFi interface detected: $wifiInterface"

$addResult = netsh wlan add profile filename="$xmlPath" interface="$wifiInterface" user=all
Write-Log "WiFi profile import: $addResult"
Remove-Item $xmlPath -Force -ErrorAction SilentlyContinue

# Force auto-connect on the named interface (without it Windows sometimes ignores the XML value)
netsh wlan set profileparameter name="$targetSSID" interface="$wifiInterface" connectionmode=auto | Out-Null
Write-Log "WiFi auto-connect enforced on interface: $wifiInterface"

# Connect and verify
netsh wlan connect name="$targetSSID" interface="$wifiInterface" | Out-Null
Start-Sleep -Seconds 8

# Set auto-connect one more time after connecting -- Windows sometimes resets it on first connect
netsh wlan set profileparameter name="$targetSSID" interface="$wifiInterface" connectionmode=auto | Out-Null

$currentSSID = (netsh wlan show interfaces) -match '^\s*SSID\s*:' |
    Where-Object { $_ -notmatch 'BSSID' } |
    ForEach-Object { ($_ -split ':\s*', 2)[1].Trim() } |
    Select-Object -First 1

if ($currentSSID -eq $targetSSID) {
    Write-Log "Connected to: $currentSSID"
} else {
    Write-Log "WARNING: Expected '$targetSSID' but connected to '$currentSSID' -- check signal or passkey." 'WARN'
}

# ===========================================================================
# 10. RESTORE CHROME AND EDGE DESKTOP SHORTCUTS + PIN CHROME TO TASKBAR
# Run last so nothing can remove them after this point.
# ===========================================================================
Write-Log "--- Restoring Chrome and Edge desktop shortcuts ---"

$wsh        = New-Object -ComObject WScript.Shell
$chromeBin  = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
$edgeBin    = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

# Desktops to sweep for stale browser shortcuts (user + public)
$allDesktops = @("$userProfile\Desktop", 'C:\Users\Public\Desktop')

# Remove ALL existing Chrome shortcuts from both desktops to prevent duplicates
foreach ($desk in $allDesktops) {
    Get-ChildItem $desk -Filter '*.lnk' -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $target = $wsh.CreateShortcut($_.FullName).TargetPath
            if ($target -like '*chrome*') {
                Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
                Write-Log "Desktop: removed old Chrome shortcut $($_.Name) from $desk"
            }
        } catch {}
    }
}

# Create a single clean Chrome shortcut on the user desktop
$chromeShortcut = "$userProfile\Desktop\Google Chrome.lnk"
if (Test-Path $chromeBin) {
    $s = $wsh.CreateShortcut($chromeShortcut)
    $s.TargetPath    = $chromeBin
    $s.IconLocation  = "$chromeBin,0"
    $s.Description   = 'Google Chrome'
    $s.Save()
    Write-Log "Created Chrome shortcut on Desktop"

    # Pin Chrome to the taskbar
    try {
        $shell  = New-Object -ComObject Shell.Application
        $folder = $shell.Namespace((Split-Path $chromeBin))
        $item   = $folder.ParseName((Split-Path $chromeBin -Leaf))
        $item.InvokeVerb('taskbarpin')
        Write-Log "Chrome pinned to taskbar"
    } catch {
        Write-Log "Could not pin Chrome to taskbar (non-fatal): $_" 'WARN'
    }
} else {
    Write-Log "Chrome executable not found at $chromeBin - shortcut not created" 'WARN'
}

# Remove ALL existing Edge shortcuts from both desktops
foreach ($desk in $allDesktops) {
    Get-ChildItem $desk -Filter '*.lnk' -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $target = $wsh.CreateShortcut($_.FullName).TargetPath
            if ($target -like '*msedge*' -or $target -like '*MicrosoftEdge*') {
                Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
                Write-Log "Desktop: removed old Edge shortcut $($_.Name) from $desk"
            }
        } catch {}
    }
}

$edgeShortcut = "$userProfile\Desktop\Microsoft Edge.lnk"
if (Test-Path $edgeBin) {
    $s = $wsh.CreateShortcut($edgeShortcut)
    $s.TargetPath   = $edgeBin
    $s.IconLocation = "$edgeBin,0"
    $s.Description  = 'Microsoft Edge'
    $s.Save()
    Write-Log "Created Edge shortcut on Desktop"
} else {
    Write-Log "Edge executable not found at $edgeBin - shortcut not created" 'WARN'
}

# ===========================================================================
# 11. REGISTER SPLASH SCREEN TO SHOW ON NEXT LOGIN
# Uses RunOnce so it fires exactly once after the reboot, then removes itself.
# ===========================================================================
Write-Log "--- Registering post-reboot splash screen ---"

$splashPath   = 'C:\Scripts\SplashScreen.html'
$chromeBinSpl = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
$edgeBinSpl   = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

if (Test-Path $splashPath) {
    # Pick whichever browser is available; Chrome preferred
    $browser = if (Test-Path $chromeBinSpl) { $chromeBinSpl } elseif (Test-Path $edgeBinSpl) { $edgeBinSpl } else { $null }

    if ($browser) {
        $splashCmd = "`"$browser`" --app=`"file:///$splashPath`" --start-fullscreen --no-first-run"
        Set-ItemProperty `
            -Path  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' `
            -Name  'PathwaysSplash' `
            -Value $splashCmd `
            -Force
        Write-Log "Splash screen registered for next login."
    } else {
        Write-Log "No browser found for splash screen - skipping." 'WARN'
    }
} else {
    Write-Log "SplashScreen.html not found at $splashPath - skipping." 'WARN'
}

# ===========================================================================
# Done
# ===========================================================================
Write-Log "=== Student Cleanup Complete ==="
Write-Log "Log saved to: $LogFile"
Write-Host ""
Write-Host "IMPORTANT: A reboot is recommended to fully apply account changes." -ForegroundColor Yellow
Write-Host "Log file: C:\Scripts\$( Split-Path $LogFile -Leaf )" -ForegroundColor Cyan
