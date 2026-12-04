<#
.SYNOPSIS
    Radtel RT-950 Pro - Complete Fresh-Windows Setup, SPI Backup, RGB565 Build & Flash
#>
param(
    [string]$ImagePath = "",
    [string]$Mode = "",
    [string]$RepoUrl = $env:REPO_URL,
    [string]$Revision = $env:FW_REVISION,
    [string]$FirmwareAction = "",
    [string]$WorkDir = $(if ($env:WORK_DIR) { $env:WORK_DIR } else { Join-Path $env:USERPROFILE "ferrite-build" }),
    [string]$BackupRoot = $(if ($env:BACKUP_ROOT) { $env:BACKUP_ROOT } else { Join-Path $env:USERPROFILE "ferrite-backups" }),
    [string]$Port = $(if ($env:PORT) { $env:PORT } else { "auto" })
)

# Use 'Continue' globally so native tools (git, rustup, pip) writing progress to stderr do not abort in PS 5.1
$ErrorActionPreference = "Continue"

$TotalSteps = 9
$Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$SessionBackupDir = Join-Path $BackupRoot "session_$Timestamp"
$CanonicalSpiBackup = Join-Path $BackupRoot "radio_spi_backup.bin"
$CanonicalMarkerBackup = Join-Path $BackupRoot "marker.bin"

function Write-Step {
    param([int]$Num, [string]$Title)
    $Pct = [int](($Num * 100) / $TotalSteps)
    Write-Host ""
    Write-Host "==============================================================================" -ForegroundColor Cyan
    Write-Host ("[Step {0}/{1} | {2,3}%] {3}" -f $Num, $TotalSteps, $Pct, $Title) -ForegroundColor Cyan
    Write-Host "==============================================================================" -ForegroundColor Cyan
}

function Write-Info {
    param([string]$Message)
    Write-Host "  -> $Message"
}

function Write-WarnMsg {
    param([string]$Message)
    Write-Host "  [WARN] $Message" -ForegroundColor Yellow
}

function Stop-WithError {
    param([string]$Message)
    Write-Host ""
    Write-Host "  [ERROR] $Message" -ForegroundColor Red
    exit 1
}

function Find-RealExe {
    param([string]$Name)
    $Cmds = Get-Command $Name -All -ErrorAction SilentlyContinue | Where-Object {
        $_.Source -and ($_.Source -notlike "*\Microsoft\WindowsApps\*")
    }
    return ($Cmds | Select-Object -First 1).Source
}

function Update-SessionPath {
    $MachinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $UserPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $ExtraPaths = @(
        (Join-Path $WorkDir ".venv\Scripts"),
        (Join-Path $env:USERPROFILE ".cargo\bin"),
        "C:\Program Files\Git\cmd",
        "C:\Program Files\Git\bin",
        "C:\Program Files (x86)\Git\cmd",
        "C:\Program Files (x86)\Git\bin",
        (Join-Path $env:LOCALAPPDATA "Programs\Git\cmd"),
        (Join-Path $env:LOCALAPPDATA "Programs\Git\bin")
    )

    $PyDirs = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Programs\Python"), "C:\Program Files", "C:\" -Filter "Python3*" -Directory -ErrorAction SilentlyContinue
    foreach ($d in $PyDirs) {
        $ExtraPaths += $d.FullName
        $ExtraPaths += (Join-Path $d.FullName "Scripts")
    }

    $ArmBins = Get-ChildItem -Path "C:\Program Files*", "C:\Program Files (x86)*" -Filter "arm-none-eabi-objcopy.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ArmBins) {
        $ExtraPaths += $ArmBins.DirectoryName
    }
    $RustToolchains = Join-Path $env:USERPROFILE ".rustup\toolchains"
    if (Test-Path $RustToolchains) {
        $LlvmBins = Get-ChildItem -Path $RustToolchains -Filter "llvm-objcopy.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($LlvmBins) {
            $ExtraPaths += $LlvmBins.DirectoryName
        }
    }
    $AllParts = ($ExtraPaths + ($MachinePath -split ";") + ($UserPath -split ";")) | Where-Object {
        $_ -and ($_ -notlike "*\Microsoft\WindowsApps*") -and (Test-Path $_)
    } | Select-Object -Unique
    $env:Path = ($AllParts -join ";")
}

function Convert-ToGitBashPath {
    param([string]$WinPath)
    $Unix = $WinPath -replace '\\', '/'
    if ($Unix -match '^([A-Za-z]):/(.*)$') {
        return "/" + $Matches[1].ToLower() + "/" + $Matches[2]
    }
    return $Unix
}

function Invoke-GitBashBuild {
    param([string]$GitBashExe, [string]$VenvScriptsWin, [string]$TargetArg, [string]$ErrorMessage)
    $VenvUnix = Convert-ToGitBashPath $VenvScriptsWin
    $BashCmd = "export PATH=`"$VenvUnix`:`$PATH`"; bash tools/mkbtf.sh $TargetArg"
    & $GitBashExe @("-c", $BashCmd)
    if ($LASTEXITCODE -ne 0) {
        Stop-WithError "$ErrorMessage (exit code $LASTEXITCODE)"
    }
}

function Write-EmbeddedFile {
    param([string]$OutPath, [string]$Tag)
    $SelfText = [System.IO.File]::ReadAllText($PSCommandPath) -replace "`r`n", "`n"
    $Pattern = "(?s)### BEGIN_$Tag ###\n(.*?)\n### END_$Tag ###"
    $Match = [regex]::Match($SelfText, $Pattern)
    if (-not $Match.Success) {
        Stop-WithError "Internal error: embedded block '$Tag' not found in script."
    }
    $Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($OutPath, ($Match.Groups[1].Value + "`n"), $Utf8NoBom)
}

function Invoke-Checked {
    param([string]$Exe, [string[]]$ArgsList, [string]$ErrorMessage)
    & $Exe @ArgsList
    if ($LASTEXITCODE -ne 0) {
        Stop-WithError "$ErrorMessage (exit code $LASTEXITCODE)"
    }
}

function Resolve-RadioComPort {
    param([string]$PyExe, [string]$RequestedPort)
    $Out = (& $PyExe "tools\dump_radio_backup.py" $RequestedPort "NUL" "--resolve-port" 2>&1)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace("$Out")) {
        $ErrTxt = ($Out -join " ").Trim()
        Stop-WithError "Could not find USB programming cable COM port. $ErrTxt"
    }
    return ("$Out".Trim().Split("`n")[-1].Trim())
}

function Test-ValidSpiBackup {
    param([string]$Candidate)
    if (-not (Test-Path $Candidate -PathType Leaf)) { return $false }
    $Info = Get-Item $Candidate
    if ($Info.Length -notin @(2097152, 4194304, 8388608)) { return $false }
    $Fs = [System.IO.File]::OpenRead($Candidate)
    try {
        $Cal = New-Object byte[] 4096
        $Fs.Seek(0xF000, [System.IO.SeekOrigin]::Begin) | Out-Null
        if ($Fs.Read($Cal, 0, 4096) -ne 4096) { return $false }
        $AllFF = $true
        $All00 = $true
        foreach ($b in $Cal) {
            if ($b -ne 0xFF) { $AllFF = $false }
            if ($b -ne 0x00) { $All00 = $false }
        }
        if ($AllFF -or $All00) { return $false }
        if ($Info.Length -ge 0x300002) {
            $Hdr = New-Object byte[] 2
            $Fs.Seek(0x300000, [System.IO.SeekOrigin]::Begin) | Out-Null
            $Fs.Read($Hdr, 0, 2) | Out-Null
            if (($Hdr[0] -eq 0x5A -and $Hdr[1] -eq 0xA5) -or ($Hdr[0] -eq 0xA5 -and $Hdr[1] -eq 0x5A)) {
                return $false
            }
        }
        return $true
    } finally {
        $Fs.Close()
    }
}

Write-Host "==============================================================================" -ForegroundColor Green
Write-Host "  Radtel RT-950 Pro - Windows Setup, Radio SPI Backup & RGB565 Flasher" -ForegroundColor Green
Write-Host "==============================================================================" -ForegroundColor Green

# ==============================================================================
Write-Step 1 "Manual Input: Bootscreen Image, Scaling Mode & Firmware Source"
# ==============================================================================
if ([string]::IsNullOrWhiteSpace($ImagePath)) {
    $ImagePath = Read-Host "  Enter path to bootscreen image (PNG/JPG/JPEG/BMP)"
}
$ImagePath = $ImagePath.Trim().Trim('"').Trim("'")
if ($ImagePath.StartsWith("~")) {
    $ImagePath = Join-Path $env:USERPROFILE $ImagePath.Substring(1).TrimStart('\', '/')
}
if ([string]::IsNullOrWhiteSpace($ImagePath) -or -not (Test-Path $ImagePath -PathType Leaf)) {
    Stop-WithError "Bootscreen image not found: $ImagePath"
}
$ImageAbs = (Resolve-Path $ImagePath -ErrorAction Stop).Path

if ([string]::IsNullOrWhiteSpace($Mode)) {
    $Mode = Read-Host "  Choose scaling mode [fill = crop to 240x320, fit = black bars] (default: fill)"
    if ([string]::IsNullOrWhiteSpace($Mode)) { $Mode = "fill" }
}
$Mode = $Mode.Trim().ToLower()
if ($Mode -notin @("fill", "fit")) {
    Stop-WithError "Invalid scaling mode '$Mode'. Must be 'fill' or 'fit'."
}

$HasExistingRepo = Test-Path (Join-Path $WorkDir ".git")
$UpdateFirmwareRepo = $true

if ($HasExistingRepo) {
    $ExistingUrl = (& git -C $WorkDir remote get-url origin 2>$null)
    $ExistingRev = (& git -C $WorkDir describe --tags --always 2>$null)
    if ([string]::IsNullOrWhiteSpace($ExistingRev)) {
        $ExistingRev = (& git -C $WorkDir rev-parse --short HEAD 2>$null)
    }

    if (-not [string]::IsNullOrWhiteSpace($FirmwareAction)) {
        $FwChoice = $FirmwareAction.Trim().ToLower()
    } elseif (-not [string]::IsNullOrWhiteSpace($Revision) -or -not [string]::IsNullOrWhiteSpace($RepoUrl)) {
        $FwChoice = "update"
    } else {
        Write-Host ""
        Write-Host "  Existing Ferrite firmware repository found in: $WorkDir" -ForegroundColor Yellow
        Write-Host "    URL      : $ExistingUrl"
        Write-Host "    Revision : $ExistingRev"
        Write-Host "    [1] Use existing local firmware (keep current revision, no download)"
        Write-Host "    [2] Download / switch to another firmware revision or URL (keeps SPI backup & venv)"
        $PromptChoice = Read-Host "  Choose option [1 or 2] (default: 1)"
        if ($PromptChoice -eq "2") { $FwChoice = "update" } else { $FwChoice = "keep" }
    }

    if ($FwChoice -in @("1", "keep", "existing")) {
        $UpdateFirmwareRepo = $false
        $RepoUrl = $ExistingUrl
    } else {
        $UpdateFirmwareRepo = $true
        if ([string]::IsNullOrWhiteSpace($RepoUrl)) {
            $InputUrl = Read-Host "  Enter Ferrite Git repository URL (Enter to keep: $ExistingUrl)"
            if ([string]::IsNullOrWhiteSpace($InputUrl)) {
                $RepoUrl = $ExistingUrl
            } else {
                $RepoUrl = $InputUrl
            }
        }
        if ([string]::IsNullOrWhiteSpace($Revision)) {
            $Revision = Read-Host "  Enter target firmware revision / tag / branch / commit (Enter for latest default branch)"
        }
    }
} else {
    $UpdateFirmwareRepo = $true
    if ([string]::IsNullOrWhiteSpace($RepoUrl)) {
        $RepoUrl = Read-Host "  Enter Ferrite firmware Git repository URL"
    }
    if ([string]::IsNullOrWhiteSpace($Revision)) {
        $Revision = Read-Host "  Enter target firmware revision / tag / branch / commit (Enter for default branch)"
    }
}

$RepoUrl = "$RepoUrl".Trim()
$Revision = "$Revision".Trim()
if ([string]::IsNullOrWhiteSpace($RepoUrl)) {
    Stop-WithError "Git repository URL is required."
}

Write-Info "Bootscreen image : $ImageAbs"
Write-Info "Scaling mode     : $Mode (240x320)"
Write-Info "Firmware action  : $(if ($UpdateFirmwareRepo) { 'Download / update firmware source' } else { 'Use existing local firmware source' })"
Write-Info "Git repository   : $RepoUrl"
if (-not [string]::IsNullOrWhiteSpace($Revision)) {
    Write-Info "Target revision  : $Revision"
}
Write-Info "Build directory  : $WorkDir"
Write-Info "Backup directory : $BackupRoot"

# ==============================================================================
Write-Step 2 "Installing Windows System Tools (Git, Python 3, ARM Toolchain)"
# ==============================================================================
Update-SessionPath

$HasWinget = [bool](Find-RealExe "winget")

$GitExe = Find-RealExe "git"
if (-not $GitExe) {
    if (-not $HasWinget) { Stop-WithError "Git is not installed and winget is unavailable. Please install Git for Windows." }
    Write-Info "Installing Git for Windows via winget..."
    Invoke-Checked "winget" @("install", "--id", "Git.Git", "-e", "--source", "winget", "--accept-package-agreements", "--accept-source-agreements") "Failed to install Git"
    Update-SessionPath
    $GitExe = Find-RealExe "git"
}
if (-not $GitExe) { Stop-WithError "Git executable not found after installation." }
Write-Info "Git found ($(& $GitExe --version))."

$SysPython = Find-RealExe "python"
if (-not $SysPython) {
    if (-not $HasWinget) { Stop-WithError "Python 3 is not installed and winget is unavailable. Please install Python 3.12." }
    Write-Info "Installing Python 3.12 via winget..."
    Invoke-Checked "winget" @("install", "--id", "Python.Python.3.12", "-e", "--source", "winget", "--accept-package-agreements", "--accept-source-agreements") "Failed to install Python"
    Update-SessionPath
    $SysPython = Find-RealExe "python"
}
if (-not $SysPython) { Stop-WithError "Real Python 3 executable not found (avoiding Windows Store alias)." }
Write-Info "Python found ($(& $SysPython --version)) at $SysPython."

if (-not (Find-RealExe "arm-none-eabi-objcopy") -and $HasWinget) {
    Write-Info "Installing ARM GNU Embedded Toolchain via winget..."
    & winget install --id Arm.GnuArmEmbeddedToolchain -e --source winget --accept-package-agreements --accept-source-agreements | Out-Null
    Update-SessionPath
}

$GitBash = @(
    "C:\Program Files\Git\bin\bash.exe",
    "C:\Program Files (x86)\Git\bin\bash.exe",
    (Join-Path $env:LOCALAPPDATA "Programs\Git\bin\bash.exe")
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $GitBash) {
    Stop-WithError "Git Bash (bash.exe) not found. Please ensure Git for Windows is installed."
}
Write-Info "Git Bash ready at: $GitBash"

# ==============================================================================
Write-Step 3 "Installing Rust Toolchain & ARM Cortex-M4F Embedded Target"
# ==============================================================================
Update-SessionPath

if (-not (Find-RealExe "rustup")) {
    Write-Info "Rust toolchain not found. Downloading rustup-init.exe (standalone GNU host)..."
    $RustupInit = Join-Path $env:TEMP "rustup-init.exe"
    Invoke-WebRequest -Uri "https://win.rustup.rs/x86_64" -OutFile $RustupInit -UseBasicParsing -ErrorAction Stop
    Invoke-Checked $RustupInit @("-y", "--default-host", "x86_64-pc-windows-gnu", "--default-toolchain", "stable") "Rustup installation failed"
    Remove-Item $RustupInit -Force -ErrorAction SilentlyContinue
    Update-SessionPath
} else {
    Write-Info "Rust toolchain found ($(& rustc --version))."
}

Write-Info "Adding embedded target 'thumbv7em-none-eabihf' and 'llvm-tools-preview'..."
Invoke-Checked "rustup" @("target", "add", "thumbv7em-none-eabihf") "Failed to add thumbv7em-none-eabihf target"
& rustup component add llvm-tools-preview | Out-Null
Update-SessionPath
Write-Info "Rust embedded build environment ready."

# ==============================================================================
Write-Step 4 "Preparing Ferrite Firmware Repository (Keep Existing or Fetch Revision)"
# ==============================================================================
if (-not $UpdateFirmwareRepo -and (Test-Path (Join-Path $WorkDir ".git"))) {
    Write-Info "Keeping existing local repository in $WorkDir without downloading..."
    # Only reset tracked firmware source files so old bootscreen patches do not conflict, while keeping .venv and target cache intact
    Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", "--", "crates/ferrite-ui/src/logo.rs", "crates/ferrite-ui/src/boot.rs", "crates/ferrite-app/src/screens/home.rs") "Failed to restore clean UI source files"
} elseif (Test-Path (Join-Path $WorkDir ".git")) {
    Write-Info "Updating existing Git repository in $WorkDir (preserving .venv and backups)..."
    Invoke-Checked $GitExe @("-C", $WorkDir, "remote", "set-url", "origin", $RepoUrl) "Failed to update remote URL"
    Invoke-Checked $GitExe @("-C", $WorkDir, "fetch", "--progress", "--tags", "--prune", "origin") "Git fetch failed"

    if (-not [string]::IsNullOrWhiteSpace($Revision)) {
        Write-Info "Checking out requested revision '$Revision'..."
        & $GitExe -C $WorkDir rev-parse --verify "origin/$Revision" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", "-B", $Revision, "origin/$Revision") "Failed to checkout remote branch $Revision"
        } else {
            Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", "--detach", $Revision) "Failed to checkout revision/tag/commit '$Revision'"
        }
    } else {
        $RemoteHead = (& $GitExe -C $WorkDir symbolic-ref --short refs/remotes/origin/HEAD 2>$null)
        if (-not [string]::IsNullOrWhiteSpace($RemoteHead)) {
            $DefaultBranch = $RemoteHead -replace '^origin/', ''
        } else {
            $DefaultBranch = (& $GitExe -C $WorkDir symbolic-ref --short HEAD 2>$null)
            if ([string]::IsNullOrWhiteSpace($DefaultBranch)) { $DefaultBranch = "main" }
        }
        Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", "-B", $DefaultBranch, "origin/$DefaultBranch") "Failed to checkout $DefaultBranch"
    }
    Invoke-Checked $GitExe @("-C", $WorkDir, "reset", "--hard") "Git reset failed"
} else {
    Write-Info "Cloning repository into $WorkDir..."
    Invoke-Checked $GitExe @("clone", "--progress", $RepoUrl, $WorkDir) "Git clone failed"
    if (-not [string]::IsNullOrWhiteSpace($Revision)) {
        Write-Info "Checking out requested revision '$Revision'..."
        Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", $Revision) "Failed to checkout revision '$Revision'"
    }
}

$CommitHash = (& $GitExe -C $WorkDir rev-parse --short HEAD)
$TagDesc = (& $GitExe -C $WorkDir describe --tags --always 2>$null)
Write-Info "Repository ready at $TagDesc ($CommitHash)."

# ==============================================================================
Write-Step 5 "Setting Up Isolated Python Virtual Environment (.venv)"
# ==============================================================================
Set-Location $WorkDir -ErrorAction Stop
$VenvScripts = Join-Path $WorkDir ".venv\Scripts"
$VenvPython = Join-Path $VenvScripts "python.exe"
$VenvPython3 = Join-Path $VenvScripts "python3.exe"

if (-not (Test-Path $VenvPython)) {
    Write-Info "Creating Python virtual environment in $WorkDir\.venv..."
    Invoke-Checked $SysPython @("-m", "venv", ".venv") "Failed to create Python virtual environment"
}

# Provide python3.exe and a cross-platform shasum shim in .venv\Scripts for Git Bash (mkbtf.sh)
Copy-Item $VenvPython $VenvPython3 -Force -ErrorAction Stop
Write-EmbeddedFile -OutPath (Join-Path $VenvScripts "shasum") -Tag "SHASUM_PY"
Update-SessionPath

Write-Info "Installing Pillow and pyserial..."
Invoke-Checked $VenvPython @("-m", "pip", "install", "--upgrade", "--quiet", "pip") "Failed to upgrade pip"
Invoke-Checked $VenvPython @("-m", "pip", "install", "--progress-bar", "on", "pillow", "pyserial") "Failed to install Pillow/pyserial"
Write-Info "Python dependencies installed."

# ==============================================================================
Write-Step 6 "Reading & Verifying Full Radio SPI Flash Backup"
# ==============================================================================
New-Item -ItemType Directory -Force -Path $BackupRoot, $SessionBackupDir -ErrorAction Stop | Out-Null

Copy-Item "crates\ferrite-ui\src\logo.rs" (Join-Path $SessionBackupDir "logo.rs.orig") -Force -ErrorAction Stop
Copy-Item "crates\ferrite-ui\src\boot.rs" (Join-Path $SessionBackupDir "boot.rs.orig") -Force -ErrorAction Stop
Copy-Item "crates\ferrite-app\src\screens\home.rs" (Join-Path $SessionBackupDir "home.rs.orig") -Force -ErrorAction SilentlyContinue

Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\dump_radio_backup.py") -Tag "DUMP_PY"

$ValidSpiBackup = ""
if (Test-ValidSpiBackup $CanonicalSpiBackup) {
    $ValidSpiBackup = $CanonicalSpiBackup
} else {
    $Candidates = Get-ChildItem -Path $env:USERPROFILE -Filter "*.bin" -Recurse -Depth 3 -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch "\\\." }
    foreach ($Cand in $Candidates) {
        if (Test-ValidSpiBackup $Cand.FullName) {
            Copy-Item $Cand.FullName $CanonicalSpiBackup -Force -ErrorAction Stop
            $ValidSpiBackup = $CanonicalSpiBackup
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($ValidSpiBackup)) {
    Write-Info "No existing verified RT-950 Pro SPI backup found. Preparing to dump SPI flash from radio..."
    Get-Process | Where-Object { $_.ProcessName -match "ferrite" } | Stop-Process -Force -ErrorAction SilentlyContinue

    # Build Backup Reader first so any compile time happens before user prompt
    Write-Info "Building Ferrite Backup Reader firmware (target/ferrite-reader.btf)..."
    Invoke-GitBashBuild -GitBashExe $GitBash -VenvScriptsWin $VenvScripts -TargetArg "reader" -ErrorMessage "Failed to build target/ferrite-reader.btf"

    Read-Host "  Connect the RT-950 Pro via programming cable, turn it ON, and press [ENTER] to start SPI backup"
    $ResolvedPort = Resolve-RadioComPort -PyExe $VenvPython -RequestedPort $Port
    Write-Info "Using serial port: $ResolvedPort"

    & $VenvPython "tools\dump_radio_backup.py" $ResolvedPort "NUL" "--probe-only" 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Info "Radio is already in Backup Reader mode. Proceeding directly to SPI dump..."
    } else {
        Write-Info "Flashing Backup Reader image to radio on $ResolvedPort..."
        Invoke-Checked $VenvPython @("tools\flash.py", $ResolvedPort, "target\ferrite-reader.btf", "--progress") "Failed to flash Backup Reader"
        Write-Info "Waiting 2 seconds for radio to enter Backup Reader mode..."
        Start-Sleep -Seconds 2
    }

    Invoke-Checked $VenvPython @("tools\dump_radio_backup.py", $ResolvedPort, $CanonicalSpiBackup, $CanonicalMarkerBackup) "SPI flash backup readout failed"
    if (-not (Test-ValidSpiBackup $CanonicalSpiBackup)) {
        Stop-WithError "Downloaded SPI backup failed calibration sector (0xF000) validation."
    }
    $ValidSpiBackup = $CanonicalSpiBackup
}

Copy-Item $ValidSpiBackup (Join-Path $SessionBackupDir "radio_spi_backup.bin") -Force -ErrorAction Stop
if (Test-Path $CanonicalMarkerBackup) {
    Copy-Item $CanonicalMarkerBackup (Join-Path $SessionBackupDir "marker.bin") -Force -ErrorAction Stop
}
Write-Info "Verified SPI flash backup ready: $ValidSpiBackup"

# ==============================================================================
Write-Step 7 "Converting Bootscreen Image to Lossless 16-Bit RGB565"
# ==============================================================================
Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\mk_bootscreen.py") -Tag "MK_BOOTSCREEN_PY"

Invoke-Checked $VenvPython @("tools\mk_bootscreen.py", $ImageAbs, $Mode) "Bootscreen RGB565 conversion failed"
Copy-Item "crates\ferrite-ui\src\logo_rgb565.bin" (Join-Path $SessionBackupDir "logo_rgb565.bin") -Force -ErrorAction Stop

# ==============================================================================
Write-Step 8 "Patching UI Code & Compiling Custom Firmware (ferrite-tx.ffw)"
# ==============================================================================
Write-Info "Writing 16-bit RGB565 fullscreen renderer into crates/ferrite-ui/src/logo.rs..."
Write-EmbeddedFile -OutPath (Join-Path $WorkDir "crates\ferrite-ui\src\logo.rs") -Tag "LOGO_RS"

Write-Info "Patching crates/ferrite-ui/src/boot.rs..."
$TempPatchPy = Join-Path $WorkDir "tools\_patch_boot.py"
Write-EmbeddedFile -OutPath $TempPatchPy -Tag "PATCH_BOOT_PY"
Invoke-Checked $VenvPython @($TempPatchPy) "Failed to patch boot.rs"
Remove-Item $TempPatchPy -Force -ErrorAction SilentlyContinue

Write-Info "Patching crates/ferrite-app/src/screens/home.rs (Toggleable Locator & Bearing HUD)..."
$TempLocPy = Join-Path $WorkDir "tools\_patch_locator.py"
Write-EmbeddedFile -OutPath $TempLocPy -Tag "PATCH_LOCATOR_PY"
Invoke-Checked $VenvPython @($TempLocPy) "Failed to patch screens/home.rs"
Remove-Item $TempLocPy -Force -ErrorAction SilentlyContinue

Write-Info "Compiling Rust firmware and packaging target/ferrite-tx.ffw..."
Invoke-GitBashBuild -GitBashExe $GitBash -VenvScriptsWin $VenvScripts -TargetArg "tx" -ErrorMessage "Firmware compilation failed"

if (-not (Test-Path "target\ferrite-tx.ffw")) {
    Stop-WithError "Compilation failed: target/ferrite-tx.ffw was not produced."
}
Copy-Item "target\ferrite-tx.ffw" (Join-Path $SessionBackupDir "ferrite-tx-$Timestamp.ffw") -Force -ErrorAction Stop
Write-Info "Firmware compiled and archived in $SessionBackupDir."

# ==============================================================================
Write-Step 9 "Flashing Custom Firmware with Verified SPI Backup"
# ==============================================================================
Get-Process | Where-Object { $_.ProcessName -match "ferrite" } | Stop-Process -Force -ErrorAction SilentlyContinue

$ResolvedPort = Resolve-RadioComPort -PyExe $VenvPython -RequestedPort $Port
Write-Info "Resolved serial port: $ResolvedPort"

& $VenvPython "tools\dump_radio_backup.py" $ResolvedPort "NUL" "--probe-only" 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Info "Rebooting radio from Backup Reader into bootloader and flashing target/ferrite-tx.ffw on $ResolvedPort..."
    & $VenvPython "tools\dump_radio_backup.py" $ResolvedPort "NUL" "--reboot-only" 2>$null
    Invoke-Checked $VenvPython @("tools\flash.py", $ResolvedPort, "target\ferrite-tx.ffw", "--backup", $ValidSpiBackup, "--dev-unsigned", "--progress") "Flashing failed"
} else {
    Read-Host "  Ensure the RT-950 Pro is connected and turned ON, then press [ENTER] to flash"
    $ResolvedPort = Resolve-RadioComPort -PyExe $VenvPython -RequestedPort $Port
    Write-Info "Flashing target/ferrite-tx.ffw on $ResolvedPort with verified SPI backup ($ValidSpiBackup)..."
    Invoke-Checked $VenvPython @("tools\flash.py", $ResolvedPort, "target\ferrite-tx.ffw", "--backup", $ValidSpiBackup, "--dev-unsigned", "--progress") "Flashing failed"
}

Write-Host ""
Write-Host "==============================================================================" -ForegroundColor Green
Write-Host "[COMPLETE | 100%] Setup, SPI backup, RGB565 conversion, compile & flash done!" -ForegroundColor Green
Write-Host "  Permanent SPI backup : $ValidSpiBackup" -ForegroundColor Green
Write-Host "  Marker sector backup : $CanonicalMarkerBackup" -ForegroundColor Green
Write-Host "  Session backup dir   : $SessionBackupDir" -ForegroundColor Green
Write-Host "  Compiled firmware    : $WorkDir\target\ferrite-tx.ffw" -ForegroundColor Green
Write-Host "==============================================================================" -ForegroundColor Green
exit 0

<#
### BEGIN_SHASUM_PY ###
#!/usr/bin/env python3
import hashlib, sys

algo = "256"
files = []
it = iter(sys.argv[1:])
for arg in it:
    if arg == "-a":
        algo = next(it, "256")
    elif arg.startswith("-a"):
        algo = arg[2:]
    elif not arg.startswith("-"):
        files.append(arg)

hname = {"1": "sha1", "224": "sha224", "256": "sha256", "384": "sha384", "512": "sha512"}.get(algo, "sha256")
for path in files:
    h = hashlib.new(hname)
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    print(f"{h.hexdigest()}  {path}")
### END_SHASUM_PY ###

### BEGIN_DUMP_PY ###
#!/usr/bin/env python3
import os, re, struct, sys, time, zlib
import serial
import serial.tools.list_ports

CONSOLE_BAUD = 115200
HDR_LEN = 10
ACK = b"\x06"
NAK = b"\x15"

def resolve_port(port_arg):
    if port_arg and port_arg.lower() != "auto":
        return port_arg
    ports = list(serial.tools.list_ports.comports())
    if not ports:
        raise RuntimeError("No COM serial port detected. Connect USB programming cable and check Windows Device Manager.")
    usb_ports = [
        p for p in ports
        if any(k in ((p.description or "") + " " + (p.hwid or "")).upper() for k in ("USB", "CH340", "CP210", "FTDI", "PL2303", "SERIAL"))
        and "BLUETOOTH" not in (p.description or "").upper()
    ]
    chosen = usb_ports[0] if usb_ports else ports[-1]
    return chosen.device

def wait_prompt(ser, timeout=2.5):
    ser.reset_input_buffer()
    ser.write(b"\r\n")
    ser.flush()
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while time.monotonic() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            buf.extend(chunk)
            if buf.endswith(b"> ") or b"\n> " in buf:
                return True
    return False

def send_cmd(ser, cmd, timeout=3.0):
    ser.reset_input_buffer()
    ser.write((cmd + "\r\n").encode("ascii"))
    ser.flush()
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while time.monotonic() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            buf.extend(chunk)
            if buf.endswith(b"> ") or b"\n> " in buf:
                break
    return buf.decode("latin1", errors="replace")

def read_exact(ser, n, timeout=2.0):
    deadline = time.monotonic() + timeout
    out = bytearray()
    while len(out) < n and time.monotonic() < deadline:
        chunk = ser.read(n - len(out))
        if chunk:
            out.extend(chunk)
    return bytes(out)

def dump_spi_once(ser, total_bytes, dump_baud):
    ser.baudrate = CONSOLE_BAUD
    ser.timeout = 0.05
    if not wait_prompt(ser, timeout=2.0):
        raise RuntimeError("Backup Reader prompt did not respond.")

    ser.reset_input_buffer()
    ser.write(f"fdump 0 {total_bytes} {dump_baud}\r\n".encode("ascii"))
    ser.flush()

    deadline = time.monotonic() + 3.0
    line = bytearray()
    while time.monotonic() < deadline:
        b = ser.read(1)
        if not b:
            continue
        line.extend(b)
        if b == b"\n":
            txt = line.decode("latin1", errors="replace").strip()
            if "ready" in txt:
                break
            if txt.startswith("fdump:") and "ready" not in txt:
                raise RuntimeError(f"Radio refused fdump: {txt}")
            line.clear()
    else:
        raise RuntimeError("Timed out waiting for fdump ready line.")

    ser.baudrate = dump_baud
    time.sleep(0.03)
    ser.reset_input_buffer()

    sync_deadline = time.monotonic() + 3.0
    rx = bytearray()
    synced = False
    while time.monotonic() < sync_deadline:
        ser.write(b"FDS1")
        ser.flush()
        time.sleep(0.04)
        if ser.in_waiting:
            rx.extend(ser.read(ser.in_waiting))
            if b"FDOK" in rx:
                synced = True
                break
    if not synced:
        ser.baudrate = CONSOLE_BAUD
        raise RuntimeError(f"Handshake failed (no FDOK at {dump_baud} baud).")

    time.sleep(0.03)
    ser.reset_input_buffer()

    spi_buf = bytearray(total_bytes)
    done = 0
    last_pct = -1
    end_crc = None

    while True:
        b0 = read_exact(ser, 1, timeout=2.5)
        if not b0:
            ser.write(NAK)
            ser.flush()
            continue
        if b0 != b"F":
            continue
        b1 = read_exact(ser, 1, timeout=1.0)
        if b1 != b"D":
            continue
        rest_hdr = read_exact(ser, HDR_LEN - 2, timeout=1.0)
        if len(rest_hdr) != HDR_LEN - 2:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        hdr = b"FD" + rest_hdr
        ftype = hdr[2]
        faddr, flen = struct.unpack("<IH", hdr[4:10])
        payload = read_exact(ser, flen, timeout=2.0)
        fcrc_raw = read_exact(ser, 4, timeout=1.0)

        if len(payload) != flen or len(fcrc_raw) != 4:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        expected_crc = struct.unpack("<I", fcrc_raw)[0]
        actual_crc = zlib.crc32(hdr + payload) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        ser.write(ACK)
        ser.flush()

        if ftype == ord("B"):
            spi_buf[faddr:faddr + flen] = payload
            done = max(done, faddr + flen)
            pct = (done * 100) // total_bytes
            if pct != last_pct:
                last_pct = pct
                print(f"\r  -> SPI flash backup progress: {pct:3d}% ({done // 1024} / {total_bytes // 1024} KB)", end="", flush=True)
        elif ftype == ord("E"):
            _st, _ln, end_crc, resends = struct.unpack("<IIII", payload[:16])
            print(f"\r  -> SPI flash backup progress: 100% ({total_bytes // 1024} / {total_bytes // 1024} KB, resends={resends})   ")
            break

    time.sleep(0.1)
    ser.baudrate = CONSOLE_BAUD
    time.sleep(0.55)
    ser.reset_input_buffer()

    calc_total_crc = zlib.crc32(spi_buf) & 0xFFFFFFFF
    if end_crc is not None and calc_total_crc != end_crc:
        raise RuntimeError(f"Whole-chip CRC32 mismatch: got {calc_total_crc:08X}, radio reported {end_crc:08X}")

    return bytes(spi_buf)

def main():
    if len(sys.argv) < 3:
        print("Usage: dump_radio_backup.py <port|auto> <out_spi.bin> [out_marker.bin]", file=sys.stderr)
        sys.exit(1)

    try:
        port = resolve_port(sys.argv[1])
    except Exception as e:
        print(str(e), file=sys.stderr)
        sys.exit(1)

    if "--resolve-port" in sys.argv:
        print(port)
        sys.exit(0)

    out_spi = sys.argv[2]
    out_marker = sys.argv[3] if len(sys.argv) > 3 and not sys.argv[3].startswith("--") else None

    ser = serial.Serial(port, CONSOLE_BAUD, timeout=0.1)
    try:
        if "--probe-only" in sys.argv:
            sys.exit(0 if wait_prompt(ser, timeout=1.2) else 1)

        if "--reboot-only" in sys.argv:
            if wait_prompt(ser, timeout=1.2):
                ser.write(b"reboot\r\n")
                ser.flush()
                time.sleep(0.05)
            sys.exit(0)

        if not wait_prompt(ser, timeout=3.0):
            raise RuntimeError(f"Backup Reader is not active on {port}.")

        flash_out = send_cmd(ser, "flash", timeout=3.0)
        m = re.search(r"flash id [0-9A-Fa-f]+ \([^,]+,\s*(\d+)\s*KB\)", flash_out)
        if not m:
            raise RuntimeError(f"Could not detect SPI flash size from reader output: {flash_out.strip()}")
        flash_kb = int(m.group(1))
        total_bytes = flash_kb * 1024
        print(f"  -> Detected SPI flash chip: {flash_kb} KB ({total_bytes // (1024 * 1024)} MB) on {port}")

        if out_marker:
            md_out = send_cmd(ser, "mdump 0x080F0000 16", timeout=3.0)
            mm = re.search(r"80F0000:\s*([0-9A-Fa-f]{2}(?:\s+[0-9A-Fa-f]{2}){15})", md_out)
            if mm:
                marker_bytes = bytes.fromhex(mm.group(1))
                with open(out_marker, "wb") as f:
                    f.write(marker_bytes)
                print(f"  -> Saved MCU marker sector (16 bytes) to {out_marker}")

        spi_data = None
        for baud in (500000, 115200):
            try:
                print(f"  -> Starting full SPI dump at {baud} baud...")
                spi_data = dump_spi_once(ser, total_bytes, baud)
                break
            except Exception as e:
                print(f"\n  [WARN] Dump at {baud} baud failed ({e}); retrying...", file=sys.stderr)

        if spi_data is None:
            raise RuntimeError("Failed to read SPI flash backup over serial.")

        tmp_path = out_spi + ".tmp"
        with open(tmp_path, "wb") as f:
            f.write(spi_data)
        os.replace(tmp_path, out_spi)
        print(f"  -> Saved verified SPI flash backup to {out_spi}")
    finally:
        ser.close()

if __name__ == "__main__":
    main()
### END_DUMP_PY ###

### BEGIN_MK_BOOTSCREEN_PY ###
#!/usr/bin/env python3
import struct, sys
from PIL import Image, ImageOps

W, H = 240, 320
MAX_BYTES = 96000

def encode_packbits_u16(pixels):
    out = bytearray()
    n = len(pixels)
    i = 0
    last_pct = -1
    while i < n:
        pct = (i * 100) // n
        if pct // 5 != last_pct // 5:
            last_pct = pct
            print(f"\r  -> RLE encoding progress: {pct:3d}%", end="", flush=True)
        run = 1
        while i + run < n and run < 129 and pixels[i + run] == pixels[i]:
            run += 1
        if run >= 2:
            out.append(128 + run - 2)
            out += struct.pack("<H", pixels[i])
            i += run
        else:
            start = i
            lit = 0
            while i < n and lit < 128:
                if i + 2 < n and pixels[i] == pixels[i + 1] == pixels[i + 2]:
                    break
                i += 1
                lit += 1
            out.append(lit - 1)
            for p in pixels[start:i]:
                out += struct.pack("<H", p)
    print("\r  -> RLE encoding progress: 100%   ")
    return bytes(out)

def to_rgb565_pixels(img, shift=0):
    raw = img.tobytes()
    pixels = []
    for j in range(0, len(raw), 3):
        r, g, b = raw[j], raw[j + 1], raw[j + 2]
        if r < 10 and g < 10 and b < 10:
            pixels.append(0)
        else:
            if shift:
                r = (r >> shift) << shift
                g = (g >> shift) << shift
                b = (b >> shift) << shift
            pixels.append(((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3))
    return pixels

def main():
    if len(sys.argv) < 2:
        print("Usage: mk_bootscreen.py <image_path> [fit|fill]", file=sys.stderr)
        sys.exit(1)

    src_path = sys.argv[1]
    mode = sys.argv[2] if len(sys.argv) > 2 else "fill"
    out_path = "crates/ferrite-ui/src/logo_rgb565.bin"

    base = Image.open(src_path).convert("RGB")
    if mode == "fit":
        base = ImageOps.pad(base, (W, H), method=Image.Resampling.LANCZOS, color=(0, 0, 0))
    else:
        base = ImageOps.fit(base, (W, H), method=Image.Resampling.LANCZOS, centering=(0.5, 0.5))

    for shift, label in (
        (0, "65,536 colors RGB565 (lossless)"),
        (1, "32,768 colors RGB555 (sharp, no blur)"),
        (2, "4,096 colors RGB444 (sharp, no blur)"),
    ):
        pixels = to_rgb565_pixels(base, shift=shift)
        rle = encode_packbits_u16(pixels)
        blob = b"RGB5" + struct.pack("<I", len(rle)) + rle
        if len(blob) <= MAX_BYTES:
            with open(out_path, "wb") as f:
                f.write(blob)
            print(f"  -> Generated {out_path}: {len(blob)} bytes, {label}, mode={mode}")
            return

    print("Error: Encoded image exceeds available MCU flash budget.", file=sys.stderr)
    sys.exit(1)

if __name__ == "__main__":
    main()
### END_MK_BOOTSCREEN_PY ###

### BEGIN_LOGO_RS ###
use crate::font4::rle_row;
use crate::panel::{Panel, H, W};
use ferrite_core::part;

pub const SIZE: usize = 112;
pub const RING: usize = 0;
pub const WIND: usize = 1;

static FULLSCREEN_RGB565: &[u8] = include_bytes!("logo_rgb565.bin");

#[cfg(not(target_os = "none"))]
fn builtin() -> [&'static [u8]; 2] {
    [crate::assets::LOGO112_RING.bits, crate::assets::LOGO112_WIND.bits]
}

#[cfg(feature = "std")]
pub fn body() -> std::vec::Vec<u8> {
    std::vec![0u8; 4]
}

pub fn present() -> bool {
    (cfg!(not(target_os = "none")) && !part::has_reader()) || part::ok(&part::LOGO)
}

pub fn is_fullscreen() -> bool {
    FULLSCREEN_RGB565.len() >= 8 && &FULLSCREEN_RGB565[0..4] == b"RGB5"
}

pub fn draw_fullscreen(lcd: &mut dyn Panel) {
    let data = FULLSCREEN_RGB565;
    if data.len() < 8 || &data[0..4] != b"RGB5" {
        return;
    }
    let rle_len = u32::from_le_bytes([data[4], data[5], data[6], data[7]]) as usize;
    let stream = &data[8..data.len().min(8 + rle_len)];

    lcd.window(0, 0, W - 1, H - 1);
    let mut row = [0u16; 240];
    let mut col = 0usize;
    let mut drawn = 0usize;
    let total = (W as usize) * (H as usize);
    let mut p = 0usize;

    while drawn < total && p < stream.len() {
        let ctrl = stream[p];
        p += 1;
        if ctrl >= 128 {
            if p + 2 > stream.len() {
                break;
            }
            let run = (ctrl as usize) - 128 + 2;
            let c = u16::from_le_bytes([stream[p], stream[p + 1]]);
            p += 2;
            for _ in 0..run {
                if drawn >= total {
                    break;
                }
                row[col] = c;
                col += 1;
                drawn += 1;
                if col == 240 {
                    lcd.push_buf(&row);
                    col = 0;
                }
            }
        } else {
            let lit = (ctrl as usize) + 1;
            for _ in 0..lit {
                if p + 2 > stream.len() || drawn >= total {
                    drawn = total;
                    break;
                }
                let c = u16::from_le_bytes([stream[p], stream[p + 1]]);
                p += 2;
                row[col] = c;
                col += 1;
                drawn += 1;
                if col == 240 {
                    lcd.push_buf(&row);
                    col = 0;
                }
            }
        }
    }
    while drawn < total {
        row[col] = 0;
        col += 1;
        drawn += 1;
        if col == 240 {
            lcd.push_buf(&row);
            col = 0;
        }
    }
}

pub struct Rows {
    start: u32,
    end: u32,
    pos: u32,
    win: [u8; 256],
    at: u32,
    n: usize,
    #[cfg(not(target_os = "none"))]
    host: Option<&'static [u8]>,
}

impl Rows {
    pub fn new(which: usize) -> Rows {
        let mut r = Rows {
            start: 0, end: 0, pos: 0, win: [0; 256], at: 0, n: 0,
            #[cfg(not(target_os = "none"))]
            host: None,
        };
        #[cfg(not(target_os = "none"))]
        if !part::has_reader() {
            r.host = Some(builtin()[which & 1]);
            return r;
        }
        let mut h = [0u8; 4];
        if part::read_body(&part::LOGO, 0, &mut h) && &h != b"FULL" && &h != b"RGB5" {
            let (lr, lw) = (u16::from_le_bytes([h[0], h[1]]) as u32, u16::from_le_bytes([h[2], h[3]]) as u32);
            (r.start, r.end) = if which == RING { (4, 4 + lr) } else { (4 + lr, 4 + lr + lw) };
        }
        r
    }

    pub fn next_row(&mut self, out: &mut [u8]) {
        let w = SIZE.min(out.len());
        #[cfg(not(target_os = "none"))]
        if let Some(b) = self.host {
            let mut p = self.pos as usize;
            rle_row(b, &mut p, w, out);
            self.pos = p as u32;
            return;
        }
        let len = self.end - self.start;
        if len == 0 {
            out[..w].fill(0);
            return;
        }
        if self.at + (self.n as u32) < len.min(self.pos + 128) || self.pos < self.at {
            let n = (len - self.pos).min(self.win.len() as u32) as usize;
            let ok = part::read_body(&part::LOGO, self.start + self.pos, &mut self.win[..n]);
            (self.at, self.n) = (self.pos, if ok { n } else { 0 });
        }
        let mut p = (self.pos - self.at) as usize;
        rle_row(&self.win[..self.n], &mut p, w, out);
        self.pos = self.at + p as u32;
    }
}
### END_LOGO_RS ###

### BEGIN_PATCH_BOOT_PY ###
path = "crates/ferrite-ui/src/boot.rs"
src = open(path, "r", encoding="utf-8").read().replace("\r\n", "\n")

old_frame = """pub fn frame(lcd: &mut impl Panel, b: &BootInfo, t: u32) {
    if !shows_card(b) {
        anim(lcd, t)
    }
}"""

new_frame = """pub fn frame(lcd: &mut impl Panel, b: &BootInfo, t: u32) {
    if crate::logo::is_fullscreen() {
        return;
    }
    if !shows_card(b) {
        anim(lcd, t)
    }
}"""

old_paint = """    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }"""

new_paint = """    if failed.is_none() && crate::logo::is_fullscreen() {
        if full {
            crate::logo::draw_fullscreen(lcd);
        }
        return;
    }
    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }"""

assert old_frame in src and old_paint in src, "Expected hooks not found in boot.rs"
src = src.replace(old_frame, new_frame, 1).replace(old_paint, new_paint, 1)
with open(path, "w", encoding="utf-8", newline="\n") as f:
    f.write(src)
print("  -> boot.rs patched successfully.")
### END_PATCH_BOOT_PY ###

### BEGIN_PATCH_LOCATOR_PY ###
import pathlib, sys

matches = [m for m in pathlib.Path("crates").rglob("home.rs") if "screens" in m.parts]
if not matches:
    print("  -> screens/home.rs not found, skipping Locator HUD.")
    sys.exit(0)

path = matches[0]
src = path.read_text(encoding="utf-8").replace("\r\n", "\n")

if "LOCATOR_HUD_ENABLED" in src:
    print("  -> screens/home.rs already patched.")
    sys.exit(0)

toggle_code = """use core::sync::atomic::{AtomicBool, Ordering};
static LOCATOR_HUD_ENABLED: AtomicBool = AtomicBool::new(false);

fn locator_hud_on() -> bool {
    LOCATOR_HUD_ENABLED.load(Ordering::Relaxed)
}

fn toggle_locator_hud(app: &mut App) {
    let next = !locator_hud_on();
    LOCATOR_HUD_ENABLED.store(next, Ordering::Relaxed);
    app.place = PlaceCache::NONE;
    app.show_toast(b"Locator & Bearing", if next { b"ON" } else { b"OFF" }, false);
}
"""

old_place = """fn place_get(app: &App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Option<(u32, Option<(u32, u16)>)> {
    let sl = &app.slots[s as usize];
    let num = sl.ch.filter(|_| s == app.active && sl.on_channel() && !live.slots[s as usize].scanning && card_kind(app, s) == 0)?.num;
    let here = super::zones::here(store)?;
    let key = Mix::new().h(&(here.lat / 10_000)).h(&(here.lon / 10_000)).h(&store.chan_version()).h(&num).get() | 1;
    let c = app.place;
    let p = if c.key == key { c.has.then_some((c.m, c.deg)) } else { store.position(num).map(|p| super::lists::dist_bearing(here, p)) };
    Some((key, p))
}

fn place_buf(p: Option<(u32, u16)>, units: u8) -> Buf<12> {
    let mut b = Buf::new();
    if let Some((m, deg)) = p {
        super::lists::place_text(m, deg, units, &mut b);
    }
    b
}"""

new_place = toggle_code + """
fn place_get(app: &App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Option<(u32, Option<(u32, u16)>)> {
    let sl = &app.slots[s as usize];
    if s != app.active || live.slots[s as usize].scanning || card_kind(app, s) != 0 {
        return None;
    }
    if !locator_hud_on() && !sl.on_channel() {
        return None;
    }
    let here = super::zones::here(store)?;
    let num = sl.ch.filter(|_| sl.on_channel()).map(|c| c.num).unwrap_or(u16::MAX);
    let hud_flag: u8 = if locator_hud_on() { 1 } else { 0 };
    let key = Mix::new()
        .h(&(here.lat / 10_000))
        .h(&(here.lon / 10_000))
        .h(&store.chan_version())
        .h(&num)
        .h(&hud_flag)
        .get()
        | 1;
    let c = app.place;
    let p = if c.key == key {
        c.has.then_some((c.m, c.deg))
    } else if num != u16::MAX {
        store.position(num).map(|p| super::lists::dist_bearing(here, p)).or_else(|| {
            if locator_hud_on() {
                nearest_target(app, here)
            } else {
                None
            }
        })
    } else if locator_hud_on() {
        nearest_target(app, here)
    } else {
        None
    };
    Some((key, p))
}

fn nearest_target(app: &App, here: crate::data::Pos) -> Option<(u32, u16)> {
    if app.set.fixed_on && (app.set.fixed.lat != 0 || app.set.fixed.lon != 0) {
        let d = super::lists::dist_bearing(here, app.set.fixed);
        if d.0 > 0 {
            return Some(d);
        }
    }
    None
}

fn place_buf(p: Option<(u32, u16)>, units: u8) -> Buf<12> {
    let mut b = Buf::new();
    if let Some((m, deg)) = p {
        super::lists::place_text(m, deg, units, &mut b);
    }
    b
}"""

old_place_fn = """pub(crate) fn place(app: &mut App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Buf<12> {
    let got = place_get(app, s, live, store);
    if let Some((key, p)) = got {
        let (m, deg) = p.unwrap_or((0, 0));
        app.place = PlaceCache { key, m, deg, has: p.is_some() };
    }
    place_buf(got.and_then(|g| g.1), app.set.units)
}"""

new_place_fn = """pub(crate) fn place(app: &mut App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Buf<12> {
    let got = place_get(app, s, live, store);
    if let Some((key, p)) = got {
        let (m, deg) = p.unwrap_or((0, 0));
        app.place = PlaceCache { key, m, deg, has: p.is_some() };
    }
    let mut out = Buf::<12>::new();
    if locator_hud_on() && got.is_some() {
        if let Some(here) = super::zones::here(store) {
            let g = super::lists::grid(here);
            out.push(&g);
            if let Some((_, deg)) = got.and_then(|x| x.1) {
                out.push(b" ");
                out.push(super::lists::compass_name(deg).as_bytes());
            }
            return out;
        }
    }
    place_buf(got.and_then(|g| g.1), app.set.units)
}"""

old_digit = """            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""
new_digit = """            (Key::Digit(0), Long) => toggle_locator_hud(app),
            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""

assert old_place in src and old_place_fn in src and old_digit in src, "Expected hooks not found in screens/home.rs"
src = src.replace(old_place, new_place, 1).replace(old_place_fn, new_place_fn, 1).replace(old_digit, new_digit, 1)
with open(path, "w", encoding="utf-8", newline="\n") as f:
    f.write(src)
print("  -> screens/home.rs patched successfully (Locator & Bearing HUD).")
### END_PATCH_LOCATOR_PY ###
#>