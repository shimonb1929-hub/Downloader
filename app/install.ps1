# Install or update Video Downloader with one double-click.
# Run from a freshly unpacked "Video Downloader" folder (through "Install or Update.bat").
#  - If Video Downloader is already on this computer, the new files are copied over it, in the
#    same folder. So the Chrome button, the Desktop icon, the tools and the settings keep working.
#  - If not, this folder becomes the app.
# Nothing is deleted. From app\tools only yt-dlp.exe is copied, and only when it is newer.
$PkgApp  = Split-Path -Parent $MyInvocation.MyCommand.Path
$PkgRoot = Split-Path -Parent $PkgApp
$ExtensionId = 'bagidnomlmojifgdgmgicinhabkhbahb'
$Title = 'Video Downloader'
Add-Type -AssemblyName System.Windows.Forms

function Show-Box([string]$text, [string]$buttons = 'OK') {
    return [string][System.Windows.Forms.MessageBox]::Show($text, $Title, $buttons)
}

function Test-AppFolder([string]$root) {
    if (-not $root) { return $false }
    try { return (Test-Path -LiteralPath (Join-Path $root 'app\downloader.ps1')) } catch { return $false }
}

function Get-FullPath([string]$p) {
    try { return [System.IO.Path]::GetFullPath($p).TrimEnd('\') } catch { return $p }
}

# The tool's version, read from the file itself (like 2026.12.12)
function Get-ToolVersion([string]$path) {
    try {
        $v = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileVersion
        if ($v -match '(\d{4})\.(\d+)\.(\d+)') { return [version]("$($Matches[1]).$($Matches[2]).$($Matches[3])") }
    } catch {}
    return $null
}

# What Chrome (or Edge) knows about the Download button. Only reads Chrome's settings files.
# Returns @{ Found; Path; Off; DevOff } - best effort, never an error.
function Get-ChromeButton {
    $info = @{ Found = $false; Path = ''; Off = $false; DevOff = $false }
    $bases = @((Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'),
               (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'))
    foreach ($base in $bases) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        $profiles = @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
                      Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })
        foreach ($prof in $profiles) {
            foreach ($name in @('Secure Preferences', 'Preferences')) {
                $file = Join-Path $prof.FullName $name
                if (-not (Test-Path -LiteralPath $file)) { continue }
                $text = ''
                try {
                    # Chrome keeps the file open: read it shared
                    $fs = New-Object System.IO.FileStream($file, 'Open', 'Read', 'ReadWrite,Delete')
                    try { $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8); $text = $sr.ReadToEnd() } finally { $fs.Dispose() }
                } catch { continue }
                $at = $text.IndexOf('"' + $ExtensionId + '":{')
                if ($at -lt 0) { continue }
                # The button's own block: from its { to the matching }
                $start = $text.IndexOf('{', $at)
                $depth = 0; $inStr = $false; $end = -1
                $max = [math]::Min($text.Length, $start + 200000)
                for ($i = $start; $i -lt $max; $i++) {
                    $c = $text[$i]
                    if ($inStr) {
                        if ($c -eq '\') { $i++ } elseif ($c -eq '"') { $inStr = $false }
                        continue
                    }
                    if ($c -eq '"') { $inStr = $true }
                    elseif ($c -eq '{') { $depth++ }
                    elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { $end = $i; break } }
                }
                if ($end -lt 0) { continue }
                $block = $text.Substring($start, $end - $start + 1)
                $p = ''
                if ($block -match '"path"\s*:\s*("(?:[^"\\]|\\.)*")') {
                    $raw = $Matches[1]
                    try { $p = [string](ConvertFrom-Json $raw) } catch {}
                    if (-not $p) { $p = $raw.Substring(1, $raw.Length - 2).Replace('\\', '\').Replace('\/', '/') }
                }
                if (-not $p) { continue }
                $off = ($block -match '"disable_reasons"\s*:\s*(\[\s*[1-9]|[1-9])') -or ($block -match '"state"\s*:\s*0\b')
                $devOff = $false
                try {
                    $prefs = [System.IO.File]::ReadAllText((Join-Path $prof.FullName 'Preferences'))
                    if ($prefs -match '"developer_mode"\s*:\s*false') { $devOff = $true }
                } catch {}
                # A button whose folder is still there wins over one whose folder is gone
                if (-not $info.Found -or ((Test-Path -LiteralPath $p) -and -not (Test-Path -LiteralPath $info.Path))) {
                    $info = @{ Found = $true; Path = $p; Off = [bool]$off; DevOff = $devOff }
                }
            }
        }
    }
    return $info
}

# Where is Video Downloader on this computer now? '' when it is not there.
function Find-Install($button) {
    $tries = @()
    # 1. The folder Chrome loads the button from (best: the button keeps working with no new steps)
    if ($button.Found -and $button.Path) { $tries += (Split-Path -Parent $button.Path) }
    # 2. Where the app last told Chrome its helper is
    foreach ($k in @('HKCU:\Software\Google\Chrome\NativeMessagingHosts\com.videodownloader.host',
                     'HKCU:\Software\Microsoft\Edge\NativeMessagingHosts\com.videodownloader.host')) {
        try {
            $v = [string](Get-Item -Path $k -ErrorAction Stop).GetValue('')
            if ($v) { $tries += (Split-Path -Parent (Split-Path -Parent $v)) }
        } catch {}
    }
    # 3. The Desktop icon
    try {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Video Downloader.lnk'
        if (Test-Path -LiteralPath $lnk) {
            $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
            if ($sc.WorkingDirectory) { $tries += (Split-Path -Parent $sc.WorkingDirectory) }
        }
    } catch {}
    foreach ($t in $tries) {
        if (Test-AppFolder $t) { return (Get-FullPath $t) }
    }
    return ''
}

function Test-AppRunning {
    $m = $null
    $ok = $false
    try { $ok = [System.Threading.Mutex]::TryOpenExisting('Local\VideoDownloaderApp', [ref]$m) } catch {}
    if ($m) { try { $m.Dispose() } catch {} }
    return $ok
}

# Close the open Video Downloader window (and anything it is downloading)
function Stop-App {
    try {
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
                   Where-Object { $_.CommandLine -and $_.CommandLine -match 'downloader\.ps1' -and $_.ProcessId -ne $PID })
        foreach ($p in $procs) {
            try { Start-Process taskkill.exe -ArgumentList ('/F /T /PID ' + $p.ProcessId) -WindowStyle Hidden -Wait } catch {}
        }
    } catch {}
    for ($i = 0; $i -lt 20 -and (Test-AppRunning); $i++) { Start-Sleep -Milliseconds 250 }
}

function Register-Helper([string]$appDir) {
    $hostJson = Join-Path $appDir 'native-host.json'
    $obj = [ordered]@{
        name            = 'com.videodownloader.host'
        description     = 'Video Downloader'
        path            = (Join-Path $appDir 'host.bat')
        type            = 'stdio'
        allowed_origins = @("chrome-extension://$ExtensionId/")
    }
    [System.IO.File]::WriteAllText($hostJson, ($obj | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
    foreach ($k in @('HKCU:\Software\Google\Chrome\NativeMessagingHosts\com.videodownloader.host',
                     'HKCU:\Software\Microsoft\Edge\NativeMessagingHosts\com.videodownloader.host')) {
        New-Item -Path $k -Force | Out-Null
        Set-Item -Path $k -Value $hostJson
    }
}

function Set-DesktopIcon([string]$appDir) {
    try {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Video Downloader.lnk'
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $s.TargetPath       = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $s.Arguments        = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "' + (Join-Path $appDir 'downloader.ps1') + '"'
        $s.WorkingDirectory = $appDir
        $s.WindowStyle      = 7
        $s.Description      = 'Video Downloader'
        $s.Save()
    } catch {}
}

function Open-ChromeExtensions {
    $exe = $null
    foreach ($c in @((Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
                     (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
                     (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe'))) {
        if ($c -and (Test-Path $c)) { $exe = $c; break }
    }
    if ($exe) { try { Start-Process -FilePath $exe -ArgumentList 'chrome://extensions/' } catch {} }
}

# ---------- Start ----------
try {
    if (-not (Test-AppFolder $PkgRoot)) {
        Show-Box "Some files are missing next to this one.`n`nRight-click the zip file > 'Extract All', then run 'Install or Update.bat' from the new folder." | Out-Null
        exit 1
    }
    if ($PkgRoot -match '\\AppData\\Local\\Temp\\|\.zip\\') {
        Show-Box "This is running from inside the zip file.`n`nRight-click the zip file > 'Extract All' first. Then open the new folder and double-click 'Install or Update.bat'." | Out-Null
        exit 1
    }

    $button  = Get-ChromeButton
    $pkgFull = Get-FullPath $PkgRoot
    $target  = Find-Install $button
    $fresh   = (-not $target)
    if ($fresh) { $target = $pkgFull }
    $inPlace = ($target -ieq $pkgFull)
    $targetApp = Join-Path $target 'app'

    if (Test-AppRunning) {
        $ans = Show-Box "Video Downloader is open. It has to close for the update (downloads that are running now will stop).`n`nClose it and go on?" 'OKCancel'
        if ($ans -ne 'OK') { exit 0 }
        Stop-App
        if (Test-AppRunning) {
            Show-Box "Video Downloader is still open. Close its window, then run 'Install or Update.bat' again." | Out-Null
            exit 1
        }
    }

    # Copy the new files over the app that is already here
    $failed = @()
    if (-not $inPlace) {
        $files = @(Get-ChildItem -LiteralPath $pkgFull -Recurse -File -Force)
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($pkgFull.Length).TrimStart('\')
            if ($rel -like '.git*') { continue }
            if ($rel -like 'app\tools\*') { continue }      # the tools: see below
            $dest = Join-Path $target $rel
            try {
                $dir = Split-Path -Parent $dest
                if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                Copy-Item -LiteralPath $f.FullName -Destination $dest -Force -ErrorAction Stop
            } catch { $failed += $rel }
        }
        # The downloader tool: only when the one in this package is newer than the one in use
        $newTool = Join-Path $PkgApp 'tools\yt-dlp.exe'
        if (Test-Path -LiteralPath $newTool) {
            $oldTool = Join-Path $targetApp 'tools\yt-dlp.exe'
            $copyTool = $true
            if (Test-Path -LiteralPath $oldTool) {
                $vNew = Get-ToolVersion $newTool
                $vOld = Get-ToolVersion $oldTool
                if ($vNew -and $vOld -and $vNew -le $vOld) { $copyTool = $false }
            }
            if ($copyTool) {
                try {
                    $toolsDir = Join-Path $targetApp 'tools'
                    if (-not (Test-Path -LiteralPath $toolsDir)) { New-Item -ItemType Directory -Path $toolsDir -Force | Out-Null }
                    Copy-Item -LiteralPath $newTool -Destination $oldTool -Force -ErrorAction Stop
                } catch { $failed += 'app\tools\yt-dlp.exe' }
            }
        }
    }
    if ($failed.Count -gt 0) {
        Show-Box ("These files could not be copied:`n" + (($failed | Select-Object -First 8) -join "`n") +
                  "`n`nClose Video Downloader and Chrome, then run 'Install or Update.bat' again.") | Out-Null
        exit 1
    }

    # Windows marks files from the internet as "blocked": clear that so it opens with no questions
    try { Get-ChildItem -LiteralPath $target -Recurse -File -Force -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue } catch {}

    try { Register-Helper $targetApp } catch {}
    if ($fresh) { Set-DesktopIcon $targetApp }

    # Open the app (it also sets up its tools the first time)
    try {
        Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "' + (Join-Path $targetApp 'downloader.ps1') + '"') -WorkingDirectory $targetApp
    } catch {}

    # The Download button in Chrome
    $extDir = Join-Path $target 'extension'
    $buttonHere = ($button.Found -and ((Get-FullPath $button.Path) -ieq (Get-FullPath $extDir)))
    $head = 'Video Downloader is updated.'
    if ($fresh) { $head = "Video Downloader is installed in this folder:`n$target`nKeep the folder there (do not move or delete it)." }

    if ($buttonHere -and -not $button.Off -and -not $button.DevOff) {
        Show-Box ("$head`n`n" +
                  "One last step: close Chrome completely (all its windows) and open it again.`n`n" +
                  "Then open a YouTube video. The Download box is at the bottom right.`n`n" +
                  "(No Download box? Double-click 'Add Download Button to Chrome.bat' in this folder:`n$target)") | Out-Null
    } elseif ($buttonHere) {
        Show-Box ("$head`n`n" +
                  "The Download button is switched off in Chrome. To switch it on (Chrome's Extensions page opens now):`n`n" +
                  "1. Turn ON 'Developer mode' (top right).`n" +
                  "2. On 'Video Downloader Button', turn the little switch ON.`n" +
                  "3. Close Chrome completely and open it again.") | Out-Null
        Open-ChromeExtensions
    } else {
        try { [System.Windows.Forms.Clipboard]::SetText($extDir) } catch {}
        Show-Box ("$head`n`n" +
                  "Now add the Download button to Chrome (one time). Chrome's Extensions page opens now:`n`n" +
                  "1. Turn ON 'Developer mode' (top right).`n" +
                  "2. Click 'Load unpacked' (top left).`n" +
                  "3. Choose the folder 'extension' (a window with it opens now), then 'Select Folder'.`n" +
                  "    The folder is: $extDir`n`n" +
                  "Then open a YouTube video. The Download box is at the bottom right.") | Out-Null
        try { Start-Process explorer.exe -ArgumentList ('"' + $extDir + '"') } catch {}
        Open-ChromeExtensions
    }
} catch {
    Show-Box ("The update did not finish.`n`nDetails: " + $_.Exception.Message) | Out-Null
    exit 1
}
