<#
.SYNOPSIS
    Vantrix-HamPack950 (Radtel RT-950 Pro) - Custom RGB565 Bootscreen, Vantrix Field Menu & Flasher
.AUTHOR
    Vantrix (DN9ZH) Heiko Zschenderlein
.LINK
    https://github.com/VANTRIX-CODE/DN9ZH-RT950Pro
#>
param(
    [string]$ImagePath = "",
    [string]$Mode = "",
    [string]$RepoUrl = $env:REPO_URL,
    [string]$Revision = $env:FW_REVISION,
    [string]$FirmwareAction = "",
    [string]$WorkDir = $(if ($env:WORK_DIR) { $env:WORK_DIR } else { Join-Path $env:USERPROFILE "ferrite-build" }),
    [string]$BackupRoot = $(if ($env:BACKUP_ROOT) { $env:BACKUP_ROOT } else { Join-Path $env:USERPROFILE "ferrite-backups" }),
    [string]$Port = $(if ($env:PORT) { $env:PORT } else { "auto" }),
    [switch]$BuildOnly,
    [switch]$FlashOnly,
    [switch]$RestoreBackup,
    [string]$ExportChannels = "",
    [string]$ImportChannels = "",
    [switch]$DryRun,
    [switch]$ReleaseZip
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
Write-Host "  Vantrix-HamPack950 (RT-950 Pro) - Setup, Backup, Vantrix Menu & Flasher" -ForegroundColor Green
Write-Host "  Author: Vantrix (DN9ZH) Heiko Zschenderlein" -ForegroundColor Green
Write-Host "==============================================================================" -ForegroundColor Green

# ==============================================================================
# Comfort Workflow Handlers: Restore Backup, Channel Clone Export/Import, Build/Flash Only
# ==============================================================================
New-Item -ItemType Directory -Force -Path $BackupRoot, $SessionBackupDir -ErrorAction SilentlyContinue | Out-Null
$ProfilePath = Join-Path $BackupRoot "vantrix_profile.json"
if (Test-Path $ProfilePath) {
    try {
        $SavedProf = Get-Content $ProfilePath -Raw | ConvertFrom-Json
        if ([string]::IsNullOrWhiteSpace($ImagePath) -and $SavedProf.last_image -and (Test-Path $SavedProf.last_image)) {
            $ImagePath = $SavedProf.last_image
        }
        if ([string]::IsNullOrWhiteSpace($Mode) -and $SavedProf.last_mode) {
            $Mode = $SavedProf.last_mode
        }
        if ([string]::IsNullOrWhiteSpace($Port) -and $SavedProf.last_port) {
            $Port = $SavedProf.last_port
        }
    } catch {}
}

Update-SessionPath
$GitExe = Find-RealExe "git"
$SysPython = Find-RealExe "python"
$GitBash = @(
    "C:\Program Files\Git\bin\bash.exe",
    "C:\Program Files (x86)\Git\bin\bash.exe",
    (Join-Path $env:LOCALAPPDATA "Programs\Git\bin\bash.exe")
) | Where-Object { Test-Path $_ } | Select-Object -First 1
$VenvScripts = Join-Path $WorkDir ".venv\Scripts"
$VenvPython = Join-Path $VenvScripts "python.exe"
$ActivePy = if (Test-Path $VenvPython) { $VenvPython } elseif ($SysPython) { $SysPython } else { "" }

if ($RestoreBackup) {
    Write-Step 6 "Restoring Verified SPI Flash Backup to RT-950 Pro"
    if (-not (Test-ValidSpiBackup $CanonicalSpiBackup)) {
        Stop-WithError "No verified SPI backup found at $CanonicalSpiBackup"
    }
    if ([string]::IsNullOrWhiteSpace($ActivePy)) { Stop-WithError "Python not available for restore." }
    Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\dump_radio_backup.py") -Tag "DUMP_PY"
    $ResolvedPort = Resolve-RadioComPort -PyExe $ActivePy -RequestedPort $Port
    Invoke-Checked $ActivePy @("tools\spirestore.py", $ResolvedPort, $CanonicalSpiBackup, "--progress") "SPI backup restore failed"
    Write-Info "SPI backup restored successfully from $CanonicalSpiBackup."
    exit 0
}

if (-not [string]::IsNullOrWhiteSpace($ExportChannels)) {
    Write-Step 6 "Exporting Extended Channel & Zone Bundle from RT-950 Pro"
    if ([string]::IsNullOrWhiteSpace($ActivePy)) { Stop-WithError "Python not available for channel export." }
    Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\vantrix_clone.py") -Tag "VANTRIX_CLONE_PY"
    $ResolvedPort = Resolve-RadioComPort -PyExe $ActivePy -RequestedPort $Port
    Invoke-Checked $ActivePy @("tools\vantrix_clone.py", $ResolvedPort, "--export", $ExportChannels) "Extended channel/zone export failed"
    exit 0
}

if (-not [string]::IsNullOrWhiteSpace($ImportChannels)) {
    Write-Step 6 "Cloning Extended Channel & Zone Bundle to RT-950 Pro"
    if ([string]::IsNullOrWhiteSpace($ActivePy)) { Stop-WithError "Python not available for channel import." }
    Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\vantrix_clone.py") -Tag "VANTRIX_CLONE_PY"
    $ResolvedPort = Resolve-RadioComPort -PyExe $ActivePy -RequestedPort $Port
    $ImportArgs = @("tools\vantrix_clone.py", $ResolvedPort, "--import", $ImportChannels)
    if ($DryRun) { $ImportArgs += "--dry" }
    Invoke-Checked $ActivePy $ImportArgs "Extended channel/zone clone failed"
    exit 0
}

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
    Invoke-Checked $GitExe @("-C", $WorkDir, "checkout", "--", "crates/") "Failed to restore clean firmware source files"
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
Copy-Item "crates\ferrite-app\src\screens\qmenu.rs" (Join-Path $SessionBackupDir "qmenu.rs.orig") -Force -ErrorAction SilentlyContinue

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
$PreviewPng = Join-Path $SessionBackupDir "bootscreen_preview.png"
& $VenvPython -c "from PIL import Image, ImageOps; im=Image.open(r'$ImageAbs').convert('RGB'); im=(ImageOps.pad(im,(240,320),color=(0,0,0)) if '$Mode'=='fit' else ImageOps.fit(im,(240,320))); im.save(r'$PreviewPng')" 2>$null
$ProfObj = @{ last_image = $ImageAbs; last_mode = $Mode; last_port = $Port; updated = (Get-Date -Format "o") }
$ProfObj | ConvertTo-Json | Set-Content -Path $ProfilePath -Encoding UTF8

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

Write-Info "Patching Vantrix Menu, Bootscreen Toggle, Locator HUD & Field Watch..."
$TempVantrixPy = Join-Path $WorkDir "tools\_patch_vantrix.py"
Write-EmbeddedFile -OutPath (Join-Path $WorkDir "tools\vantrix_clone.py") -Tag "VANTRIX_CLONE_PY"
Write-EmbeddedFile -OutPath $TempVantrixPy -Tag "PATCH_VANTRIX_PY"
Invoke-Checked $VenvPython @($TempVantrixPy) "Failed to patch Vantrix Menu"
Remove-Item $TempVantrixPy -Force -ErrorAction SilentlyContinue

Write-Info "Compiling Rust firmware and packaging target/ferrite-tx.ffw..."
Invoke-GitBashBuild -GitBashExe $GitBash -VenvScriptsWin $VenvScripts -TargetArg "tx" -ErrorMessage "Firmware compilation failed"

if (-not (Test-Path "target\ferrite-tx.ffw")) {
    Stop-WithError "Compilation failed: target/ferrite-tx.ffw was not produced."
}
Copy-Item "target\ferrite-tx.ffw" (Join-Path $SessionBackupDir "ferrite-tx-$Timestamp.ffw") -Force -ErrorAction Stop
Write-Info "Firmware compiled and archived in $SessionBackupDir."
if ($ReleaseZip) {
    $DistDir = Join-Path $WorkDir "dist"
    New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
    $ZipPath = Join-Path $DistDir "Vantrix-HamPack950-$Timestamp.zip"
    Compress-Archive -Path "target\ferrite-tx.ffw", $PreviewPng -DestinationPath $ZipPath -Force
    Write-Info "Created release bundle: $ZipPath"
}
if ($BuildOnly) {
    Write-Info "--BuildOnly set: skipping flash step."
    exit 0
}

# ==============================================================================
if ($FlashOnly -and -not (Test-Path "target\ferrite-tx.ffw")) { Stop-WithError "--FlashOnly set, but target\ferrite-tx.ffw does not exist." }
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

### BEGIN_VANTRIX_CLONE_PY ###
#!/usr/bin/env python3
import argparse, datetime, json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ferrite_link as fl  # noqa: E402


def parse_dump_lines(dump_text):
    zones = []
    channels = []
    other = []
    for raw in dump_text.splitlines():
        line = raw.strip()
        if not line:
            continue
        m_z = re.match(r"^zone\s+(\d+)\s+(.*)$", line)
        m_c = re.match(r"^ch\s+(\d+)\s+(.*)$", line)
        if m_z:
            zones.append({"index": int(m_z.group(1)), "cmd": line, "args": m_z.group(2)})
        elif m_c:
            channels.append({"index": int(m_c.group(1)), "cmd": line, "args": m_c.group(2)})
        else:
            other.append(line)
    return zones, channels, other


def read_extended_from_radio(port):
    r = fl.Radio(port)
    info = {
        "build": getattr(r, "build", "unknown"),
        "port": getattr(r, "port", port),
    }
    raw_dump = r.cmd("dump")
    zones, channels, other = parse_dump_lines(raw_dump)
    extra_sections = {}
    for cmd_name in ("info", "set", "pos", "wp", "quick"):
        try:
            out = r.cmd(cmd_name).strip()
            if out and "unknown" not in out.lower() and "no such" not in out.lower():
                extra_sections[cmd_name] = out
        except Exception:
            pass

    payload = {
        "format": "vantrix-hampack950-ext-v1",
        "exported_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "radio": info,
        "counts": {"zones": len(zones), "channels": len(channels)},
        "zones": zones,
        "channels": channels,
        "other_dump_lines": other,
        "raw_dump": raw_dump,
        "extended_sections": extra_sections,
    }
    return payload


def write_extended_bundle(payload, out_path):
    out_abs = os.path.abspath(out_path)
    os.makedirs(os.path.dirname(out_abs) or ".", exist_ok=True)
    if out_abs.lower().endswith(".json"):
        json_path = out_abs
        dump_path = os.path.splitext(out_abs)[0] + ".dump"
    else:
        dump_path = out_abs
        json_path = os.path.splitext(out_abs)[0] + ".vxclone.json"

    with open(json_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, indent=2, ensure_ascii=False)
        f.write("\n")

    with open(dump_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"# Vantrix-HamPack950 Extended Channel/Zone Export ({payload['exported_at']})\n")
        f.write(f"# Radio build: {payload['radio'].get('build', 'unknown')} | Zones: {payload['counts']['zones']} | Channels: {payload['counts']['channels']}\n")
        for z in payload["zones"]:
            f.write(z["cmd"] + "\n")
        for c in payload["channels"]:
            f.write(c["cmd"] + "\n")
        for sec_name, sec_txt in payload.get("extended_sections", {}).items():
            f.write(f"# --- section: {sec_name} ---\n")
            for ln in sec_txt.splitlines():
                f.write("# " + ln + "\n")

    return json_path, dump_path


def load_lines_from_file(in_path):
    ext = os.path.splitext(in_path)[1].lower()
    if ext == ".json":
        with open(in_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        lines = []
        for z in data.get("zones", []):
            if isinstance(z, dict) and z.get("cmd"):
                lines.append(z["cmd"].strip())
            elif isinstance(z, str):
                lines.append(z.strip())
        for c in data.get("channels", []):
            if isinstance(c, dict) and c.get("cmd"):
                lines.append(c["cmd"].strip())
            elif isinstance(c, str):
                lines.append(c.strip())
        if not lines and data.get("raw_dump"):
            for raw in data["raw_dump"].splitlines():
                s = raw.strip()
                if s and not s.startswith("#") and re.match(r"^(ch|zone)\s+\d+\s+", s):
                    lines.append(s)
        return lines, data
    else:
        lines = []
        with open(in_path, "r", encoding="utf-8", errors="replace") as f:
            for raw in f:
                s = raw.strip()
                if s and not s.startswith("#"):
                    lines.append(s)
        return lines, None


def import_to_radio(port, in_path, dry_run=False):
    want, meta = load_lines_from_file(in_path)
    if not want:
        raise RuntimeError(f"No valid zone/channel commands found in {in_path}")

    r = fl.Radio(port)
    print(f"  -> Connected to radio build: {getattr(r, 'build', 'unknown')} on {getattr(r, 'port', port)}")
    if meta and meta.get("format"):
        print(f"  -> Extended bundle format: {meta['format']} (exported {meta.get('exported_at', 'n/a')})")

    nums = {(m.group(1), int(m.group(2))) for l in want if (m := re.match(r"^(ch|zone)\s+(\d+)\s+", l))}
    have = [l.strip() for l in r.cmd("dump").splitlines() if re.match(r"^(ch|zone)\s+\d+\s+", l.strip())]
    extra = [l for l in have if (m := re.match(r"^(ch|zone)\s+(\d+)\s+", l)) and (m.group(1), int(m.group(2))) not in nums]
    if extra:
        print(f"  -> Existing entries on radio not in bundle ({len(extra)}, preserved as-is):")
        for l in extra[:10]:
            print("       ", l)
        if len(extra) > 10:
            print(f"        ... (+{len(extra) - 10} more)")

    if dry_run:
        print(f"  -> Dry-run check passed: {len(want)} zone/channel lines ready to clone.")
        return

    for i, cmd_line in enumerate(want, 1):
        out = r.cmd(cmd_line).strip()
        low = out.lower()
        if "invalid" in low or "can't" in low or "no such" in low or low.startswith("err"):
            raise RuntimeError(f"Line {i} refused by radio: {cmd_line} -> {out}")
        print(f"\r  -> Cloning progress: {i}/{len(want)}", end="", flush=True)
    print(f"\n  -> Successfully cloned {len(want)} zone/channel entries.")


def main():
    ap = argparse.ArgumentParser(description="Vantrix-HamPack950 Extended Channel & Zone Exporter / Cloner")
    ap.add_argument("port")
    ap.add_argument("--export", dest="export_path", default="")
    ap.add_argument("--import", dest="import_path", default="")
    ap.add_argument("--dry", action="store_true")
    args = ap.parse_args()

    if args.export_path:
        payload = read_extended_from_radio(args.port)
        jpath, dpath = write_extended_bundle(payload, args.export_path)
        print(f"  -> Exported Extended JSON bundle : {jpath}")
        print(f"  -> Exported channel/zone dump  : {dpath}")
        print(f"  -> Total zones={payload['counts']['zones']}, channels={payload['counts']['channels']}")
        return

    if args.import_path:
        import_to_radio(args.port, args.import_path, dry_run=args.dry)
        return

    ap.print_help()
    sys.exit(1)


if __name__ == "__main__":
    main()
### END_VANTRIX_CLONE_PY ###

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

static BOOT_LOGO_ENABLED: core::sync::atomic::AtomicBool = core::sync::atomic::AtomicBool::new(true);

pub fn boot_logo_enabled() -> bool {
    BOOT_LOGO_ENABLED.load(core::sync::atomic::Ordering::Relaxed)
}

pub fn set_boot_logo_enabled(on: bool) {
    BOOT_LOGO_ENABLED.store(on, core::sync::atomic::Ordering::Relaxed);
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
    if crate::logo::is_fullscreen() && b.owner.is_none() {
        return;
    }
    if !shows_card(b) {
        anim(lcd, t)
    }
}"""

old_paint = """    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }"""

new_paint = """    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }
    if failed.is_none() && crate::logo::is_fullscreen() {
        if full {
            crate::logo::draw_fullscreen(lcd);
        }
        return;
    }"""

assert old_frame in src and old_paint in src, "Expected hooks not found in boot.rs"
src = src.replace(old_frame, new_frame, 1).replace(old_paint, new_paint, 1)
with open(path, "w", encoding="utf-8", newline="\n") as f:
    f.write(src)
print("  -> boot.rs patched successfully.")
### END_PATCH_BOOT_PY ###

### BEGIN_PATCH_VANTRIX_PY ###
import pathlib, sys

# --- 0. Patch crates/ferrite-app/src/settings.rs & persist.rs for persistent Vantrix settings ---
smatches = [m for m in pathlib.Path("crates").rglob("settings.rs") if "ferrite-app" in m.parts]
if smatches:
    spath = smatches[0]
    ssrc = spath.read_text(encoding="utf-8").replace("\r\n", "\n")
    assert "pub air_freq: bool," in ssrc and "air_freq: false," in ssrc, "air_freq not found in settings.rs"
    ssrc = ssrc.replace(
        "pub air_freq: bool,",
        "pub air_freq: bool,\n    pub vantrix_loc: bool,\n    pub vantrix_rly: bool,\n    pub vantrix_sm: bool,\n    pub vantrix_watch: u8,\n    pub vantrix_emcom: bool,",
        1,
    ).replace(
        "air_freq: false,",
        "air_freq: false,\n        vantrix_loc: false,\n        vantrix_rly: false,\n        vantrix_sm: false,\n        vantrix_watch: 0,\n        vantrix_emcom: false,",
        1,
    )
    spath.write_text(ssrc, encoding="utf-8", newline="\n")
    print("  -> settings.rs patched successfully (persistent Vantrix field settings).")

pmatches = [m for m in pathlib.Path("crates").rglob("persist.rs") if "ferrite-app" in m.parts]
if pmatches:
    ppath = pmatches[0]
    psrc = ppath.read_text(encoding="utf-8").replace("\r\n", "\n")
    assert "theme_color, air_freq });" in psrc, "persist! tail not found in persist.rs"
    psrc = psrc.replace(
        "theme_color, air_freq });",
        "theme_color, air_freq, vantrix_loc, vantrix_rly, vantrix_sm, vantrix_watch, vantrix_emcom });",
        1,
    )
    ppath.write_text(psrc, encoding="utf-8", newline="\n")
    print("  -> persist.rs patched successfully (persistent Vantrix flash layout).")

# --- 1. Patch crates/ferrite-app/src/screens/qmenu.rs with the extended "Vantrix" Menu ---
qmatches = [m for m in pathlib.Path("crates").rglob("qmenu.rs") if "screens" in m.parts]
if not qmatches:
    print("  -> screens/qmenu.rs not found, skipping Vantrix menu.")
    sys.exit(0)

qpath = qmatches[0]
qsrc = qpath.read_text(encoding="utf-8").replace("\r\n", "\n")

vantrix_qmenu_addon = """
// ==============================================================================
// Vantrix-HamPack950 Extended Field, EMCOM & Utility Menu (Vantrix DN9ZH)
// ==============================================================================
use core::sync::atomic::{AtomicBool, AtomicU16, AtomicU32, AtomicU8, Ordering};

static VANTRIX_OPEN: AtomicBool = AtomicBool::new(false);
static VANTRIX_DRAWN: AtomicBool = AtomicBool::new(false);
static VANTRIX_SEL: AtomicU8 = AtomicU8::new(0);
static VANTRIX_LAST_MS: AtomicU32 = AtomicU32::new(0);
static VANTRIX_WATCH_MS: AtomicU32 = AtomicU32::new(0);
static VANTRIX_WARNED: AtomicBool = AtomicBool::new(false);
static VANTRIX_LOWV_WARNED: AtomicBool = AtomicBool::new(false);
static VANTRIX_BATT_MV: AtomicU16 = AtomicU16::new(0);
static VANTRIX_REV_ON: AtomicBool = AtomicBool::new(false);

pub(crate) static LOCATOR_HUD_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static RELAY_INFO_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static SMETER_DBM_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static FIELD_WATCH_MODE: AtomicU8 = AtomicU8::new(0);
pub(crate) static EMCOM_MODE_ON: AtomicBool = AtomicBool::new(false);

const V_BOX: (i32, i32, i32, i32) = (16, 62, 208, 188);
const V_ROWS: usize = 8;
const V_ROW_H: i32 = 19;
const V_IDLE_MS: u32 = 9000;

pub(crate) fn vantrix_is_open() -> bool {
    VANTRIX_OPEN.load(Ordering::Relaxed)
}

pub(crate) fn vantrix_touch(now: u32) {
    VANTRIX_WATCH_MS.store(now, Ordering::Relaxed);
    VANTRIX_WARNED.store(false, Ordering::Relaxed);
}

fn vantrix_watch_timeout_ms(mode: u8) -> Option<u32> {
    match mode {
        1 => Some(15 * 60 * 1000),
        2 => Some(30 * 60 * 1000),
        3 => Some(60 * 60 * 1000),
        _ => None,
    }
}

pub(crate) fn vantrix_sync_from_set(set: &crate::settings::Settings) {
    LOCATOR_HUD_ON.store(set.vantrix_loc, Ordering::Relaxed);
    RELAY_INFO_ON.store(set.vantrix_rly, Ordering::Relaxed);
    SMETER_DBM_ON.store(set.vantrix_sm, Ordering::Relaxed);
    FIELD_WATCH_MODE.store(set.vantrix_watch, Ordering::Relaxed);
    EMCOM_MODE_ON.store(set.vantrix_emcom, Ordering::Relaxed);
}

pub(crate) fn vantrix_note_batt(mv: u16) {
    if mv > 0 {
        let prev = VANTRIX_BATT_MV.swap(mv, Ordering::Relaxed);
        if prev != mv && vantrix_is_open() {
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
    }
}

pub(crate) fn vantrix_open(app: &mut App) {
    app.keys.kill(None);
    if app.toast.is_some_and(|t| t.center) {
        app.toast = None;
        app.drawn.popup_gone = true;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    VANTRIX_DRAWN.store(false, Ordering::Relaxed);
    VANTRIX_OPEN.store(true, Ordering::Relaxed);
    vantrix_touch(app.now);
}

pub(crate) fn vantrix_close(app: &mut App) {
    if VANTRIX_OPEN.swap(false, Ordering::Relaxed) {
        if VANTRIX_DRAWN.swap(false, Ordering::Relaxed) {
            app.drawn.qmenu_gone = true;
        }
    }
}

fn vantrix_toggle_row(app: &mut App, row: u8) {
    match row {
        0 => {
            app.set.boot_card = !app.set.boot_card;
            ferrite_ui::logo::set_boot_logo_enabled(!app.set.boot_card);
        }
        1 => {
            app.set.vantrix_loc = !app.set.vantrix_loc;
            LOCATOR_HUD_ON.store(app.set.vantrix_loc, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        2 => {
            app.set.vantrix_rly = !app.set.vantrix_rly;
            RELAY_INFO_ON.store(app.set.vantrix_rly, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        3 => {
            app.set.vantrix_sm = !app.set.vantrix_sm;
            SMETER_DBM_ON.store(app.set.vantrix_sm, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        4 => {
            let next_mode = (app.set.vantrix_watch + 1) % 4;
            app.set.vantrix_watch = next_mode;
            FIELD_WATCH_MODE.store(next_mode, Ordering::Relaxed);
            vantrix_touch(app.now);
        }
        5 => {
            let next_emcom = !app.set.vantrix_emcom;
            app.set.vantrix_emcom = next_emcom;
            EMCOM_MODE_ON.store(next_emcom, Ordering::Relaxed);
            if next_emcom {
                let s = app.active as usize;
                if s < app.slots.len() {
                    app.slots[s].cfg.power = 2;
                }
                if app.set.vantrix_watch == 0 {
                    app.set.vantrix_watch = 1;
                    FIELD_WATCH_MODE.store(1, Ordering::Relaxed);
                }
                vantrix_touch(app.now);
                app.show_toast(b"EMCOM 1-Tap", b"HIGH PWR + Watch", false);
            } else {
                app.show_toast(b"EMCOM", b"Normal Field Mode", false);
            }
        }
        6 => {
            let next_rev = !VANTRIX_REV_ON.load(Ordering::Relaxed);
            VANTRIX_REV_ON.store(next_rev, Ordering::Relaxed);
            let s = app.active as usize;
            if s < app.slots.len() {
                app.slots[s].cfg.reverse = next_rev;
            }
            app.place = super::home::PlaceCache::NONE;
        }
        _ => {}
    }
}

pub(crate) fn vantrix_key_down(app: &mut App, key: Key) -> bool {
    vantrix_touch(app.now);
    if !vantrix_is_open() {
        return false;
    }
    if key == Key::PTT {
        vantrix_close(app);
        return false;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    app.keys.kill(Some(key));
    let sel = VANTRIX_SEL.load(Ordering::Relaxed);
    match key {
        Key::Ptt(k) => {
            app.ptt_block |= ptt_bit(k);
        }
        Key::Up => {
            let next = if sel == 0 { (V_ROWS - 1) as u8 } else { sel - 1 };
            VANTRIX_SEL.store(next, Ordering::Relaxed);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        Key::Down => {
            let next = (sel + 1) % (V_ROWS as u8);
            VANTRIX_SEL.store(next, Ordering::Relaxed);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        Key::Menu | Key::Right | Key::Left => {
            vantrix_toggle_row(app, sel);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        _ => vantrix_close(app),
    }
    true
}

pub(crate) fn vantrix_knob(app: &mut App, d: i32) -> bool {
    vantrix_touch(app.now);
    if !vantrix_is_open() {
        return false;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    let sel = VANTRIX_SEL.load(Ordering::Relaxed) as i32;
    let n = V_ROWS as i32;
    let next = (sel + d).rem_euclid(n) as u8;
    VANTRIX_SEL.store(next, Ordering::Relaxed);
    VANTRIX_DRAWN.store(false, Ordering::Relaxed);
    true
}

pub(crate) fn vantrix_tick(app: &mut App) {
    if vantrix_is_open() {
        let last = VANTRIX_LAST_MS.load(Ordering::Relaxed);
        if app.now.wrapping_sub(last) >= V_IDLE_MS || app.dark() || app.locked() || !matches!(app.screen, Screen::Home) {
            vantrix_close(app);
        }
    }
    if let Some(timeout_ms) = vantrix_watch_timeout_ms(FIELD_WATCH_MODE.load(Ordering::Relaxed)) {
        let start = VANTRIX_WATCH_MS.load(Ordering::Relaxed);
        if start == 0 {
            VANTRIX_WATCH_MS.store(app.now, Ordering::Relaxed);
        } else if app.now.wrapping_sub(start) >= timeout_ms && !VANTRIX_WARNED.swap(true, Ordering::Relaxed) {
            app.show_toast(b"Vantrix Watch", b"Check-In Due!", false);
        }
    }
    let mv = VANTRIX_BATT_MV.load(Ordering::Relaxed);
    if mv > 0 && mv < 6800 && !VANTRIX_LOWV_WARNED.swap(true, Ordering::Relaxed) {
        app.show_toast(b"Batt Low", b"< 6.80V Field Alert", false);
    } else if mv >= 6950 {
        VANTRIX_LOWV_WARNED.store(false, Ordering::Relaxed);
    }
}

fn vantrix_draw(app: &mut App, lcd: &mut impl Panel) {
    if !vantrix_is_open() || VANTRIX_DRAWN.load(Ordering::Relaxed) {
        return;
    }
    let (x, y, bw, bh) = V_BOX;
    let sel = VANTRIX_SEL.load(Ordering::Relaxed) as usize;
    vantrix_sync_from_set(&app.set);
    let boot_rgb = !app.set.boot_card;
    let loc_on = app.set.vantrix_loc;
    let rly_on = app.set.vantrix_rly;
    let sm_on = app.set.vantrix_sm;
    let watch_val: &[u8] = match app.set.vantrix_watch {
        1 => b"15m",
        2 => b"30m",
        3 => b"60m",
        _ => b"OFF",
    };
    let emcom_on = app.set.vantrix_emcom;
    let rev_on = VANTRIX_REV_ON.load(Ordering::Relaxed);

    let mv = VANTRIX_BATT_MV.load(Ordering::Relaxed);
    let mut batt_buf = Buf::<8>::new();
    if mv > 0 {
        let v = mv / 1000;
        let d = (mv % 1000) / 10;
        if d < 10 {
            let _ = uwrite!(batt_buf, "{}.0{}V", v, d);
        } else {
            let _ = uwrite!(batt_buf, "{}.{}V", v, d);
        }
    } else {
        batt_buf.set(b"--.-V");
    }

    let items: [(&[u8], &[u8], u16); V_ROWS] = [
        (b"Bootscreen", if boot_rgb { b"RGB565" } else { b"Owner" }, if boot_rgb { GREEN } else { TEXT }),
        (b"Locator HUD", if loc_on { b"ON" } else { b"OFF" }, if loc_on { GREEN } else { SUB }),
        (b"Relay Info", if rly_on { b"ON" } else { b"OFF" }, if rly_on { GREEN } else { SUB }),
        (b"S-Meter dBm", if sm_on { b"ON" } else { b"OFF" }, if sm_on { GREEN } else { SUB }),
        (b"Field Watch", watch_val, if app.set.vantrix_watch != 0 { GREEN } else { SUB }),
        (b"EMCOM 1-Tap", if emcom_on { b"ACTIVE" } else { b"OFF" }, if emcom_on { RED } else { SUB }),
        (b"Reverse", if rev_on { b"ON" } else { b"OFF" }, if rev_on { GREEN } else { SUB }),
        (b"Battery", batt_buf.as_bytes(), if mv > 0 && mv < 6800 { RED } else { AMBER }),
    ];

    canvas::banded_over(lcd, x, y, bw, bh, |b| {
        b.fill_r(x, y, bw, bh, 4, BLUE);
        b.fill_r(x + 1, y + 1, bw - 2, bh - 2, 3, TOAST);
        b.fill(x + 2, y + 2, bw - 4, 21, FOCUS);
        b.fill(x + 2, y + 23, bw - 4, 1, BLUE);
        w::field(b, x + 8, bw - 16, y + 2, y + 23, y + 16, b"Vantrix   DN9ZH", const { &w::st(&UI_12B, BLUE, FOCUS, Align::Right) });

        for (i, (name, val, fg)) in items.iter().enumerate() {
            let ry = y + 26 + (i as i32) * V_ROW_H;
            let active = i == sel;
            let row_bg = if active { AMBER } else { TOAST };
            let name_fg = if active { BLUE_FG } else { TEXT };
            let val_fg = if active { BLUE_FG } else { *fg };
            if active {
                b.fill(x + 3, ry, bw - 6, V_ROW_H, row_bg);
            }
            let base = ry + 14;
            w::field(b, x + 10, 118, ry, ry + V_ROW_H, base, name, &w::st(&UI_12B, name_fg, row_bg, Align::Left));
            w::field(b, x + bw - 68, 58, ry, ry + V_ROW_H, base, val, &w::st(&UI_12B, val_fg, row_bg, Align::Right));
        }
    });
    VANTRIX_DRAWN.store(true, Ordering::Relaxed);
}
"""

assert "pub(crate) fn expire(app: &mut App) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn expire(app: &mut App) {",
    "pub(crate) fn expire(app: &mut App) {\n    vantrix_tick(app);",
    1,
)
assert "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {\n    if vantrix_key_down(app, key) { return true; }\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    1,
)
assert "pub(crate) fn knob(app: &mut App, d: i32) -> bool {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn knob(app: &mut App, d: i32) -> bool {\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    "pub(crate) fn knob(app: &mut App, d: i32) -> bool {\n    if vantrix_knob(app, d) { return true; }\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    1,
)
assert "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {\n    let Some(mut q) = app.qmenu else { return };",
    "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {\n    if vantrix_is_open() { vantrix_draw(app, lcd); return; }\n    let Some(mut q) = app.qmenu else { return };",
    1,
)
assert "pub(crate) fn unseen(app: &mut App) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn unseen(app: &mut App) {",
    "pub(crate) fn unseen(app: &mut App) {\n    VANTRIX_DRAWN.store(false, Ordering::Relaxed);",
    1,
)
assert "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some()\n}" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some()\n}",
    "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some() || vantrix_is_open()\n}",
    1,
)
assert "let (x, y, bw, bh) = BOX;" in qsrc
qsrc = qsrc.replace(
    "    let (x, y, bw, bh) = BOX;\n    if super::home::uncover(app, lcd, BOX) {",
    "    let (x, y, bw, bh) = if app.qmenu.is_some() { BOX } else { V_BOX };\n    if super::home::uncover(app, lcd, (x, y, bw, bh)) {",
    1,
)

if "#[cfg(test)]" in qsrc:
    qsrc = qsrc.replace("#[cfg(test)]", vantrix_qmenu_addon + "\n#[cfg(test)]", 1)
else:
    qsrc = qsrc + "\n" + vantrix_qmenu_addon

qpath.write_text(qsrc, encoding="utf-8", newline="\n")
print("  -> screens/qmenu.rs patched successfully (8-row Vantrix Field Menu).")

# --- 1b. Patch crates/ferrite-app/src/screens/mod.rs ---
mmatches = [m for m in pathlib.Path("crates").rglob("mod.rs") if "screens" in m.parts]
if mmatches:
    mpath = mmatches[0]
    msrc = mpath.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "self.note_device(dev);" in msrc:
        msrc = msrc.replace(
            "self.note_device(dev);",
            "self.note_device(dev);\n        qmenu::vantrix_sync_from_set(&self.set);\n        qmenu::vantrix_note_batt(dev.battery_mv);",
            1,
        )
        mpath.write_text(msrc, encoding="utf-8", newline="\n")
        print("  -> screens/mod.rs patched successfully.")

# --- 2. Patch crates/ferrite-app/src/screens/home.rs ---
hmatches = [m for m in pathlib.Path("crates").rglob("home.rs") if "screens" in m.parts]
if not hmatches:
    print("  -> screens/home.rs not found, skipping.")
    sys.exit(0)

hpath = hmatches[0]
hsrc = hpath.read_text(encoding="utf-8").replace("\r\n", "\n")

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

new_place = """fn vantrix_hud_on() -> bool {
    super::qmenu::LOCATOR_HUD_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_relay_on() -> bool {
    super::qmenu::RELAY_INFO_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_smeter_on() -> bool {
    super::qmenu::SMETER_DBM_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_any_hud() -> bool {
    vantrix_hud_on() || vantrix_relay_on() || vantrix_smeter_on()
}

fn place_get(app: &App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Option<(u32, Option<(u32, u16)>)> {
    let sl = &app.slots[s as usize];
    if s != app.active || live.slots[s as usize].scanning || card_kind(app, s) != 0 {
        return None;
    }
    if !vantrix_any_hud() && !sl.on_channel() {
        return None;
    }
    let here = super::zones::here(store);
    let num = sl.ch.filter(|_| sl.on_channel()).map(|c| c.num).unwrap_or(u16::MAX);
    let flags: u8 = (vantrix_hud_on() as u8)
        | ((vantrix_relay_on() as u8) << 1)
        | ((vantrix_smeter_on() as u8) << 2);
    let lv = &live.slots[s as usize];
    let rssi_tag: i16 = if vantrix_smeter_on() && lv.squelch_open { lv.rssi } else { 0 };
    let cfg = sl.cfg();
    let key = Mix::new()
        .h(&here.map(|p| p.lat / 10_000).unwrap_or(0))
        .h(&here.map(|p| p.lon / 10_000).unwrap_or(0))
        .h(&store.chan_version())
        .h(&num)
        .h(&flags)
        .h(&rssi_tag)
        .h(&cfg.offset)
        .h(&cfg.tx_tone)
        .get()
        | 1;
    let c = app.place;
    let p = if c.key == key {
        c.has.then_some((c.m, c.deg))
    } else if let Some(h) = here {
        if num != u16::MAX {
            store.position(num).map(|p| super::lists::dist_bearing(h, p)).or_else(|| {
                if vantrix_hud_on() {
                    nearest_target(app, h)
                } else {
                    None
                }
            })
        } else if vantrix_hud_on() {
            nearest_target(app, h)
        } else {
            None
        }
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
    let show_rly = vantrix_relay_on() && s == app.active;
    let show_loc = vantrix_hud_on() && got.is_some() && s == app.active;

    if show_rly {
        let cfg = app.slots[s as usize].cfg();
        if cfg.split {
            out.push(b"SPL");
        } else if cfg.offset != 0 {
            let khz = cfg.offset / 100;
            let sign = if khz > 0 { b"+" as &[u8] } else { b"-" };
            let ak = khz.unsigned_abs();
            out.push(sign);
            if ak >= 1000 {
                let _ = uwrite!(out, "{}.{}M", ak / 1000, (ak % 1000) / 100);
            } else {
                let _ = uwrite!(out, "{}k", ak);
            }
        } else {
            out.push(b"SMP");
        }
        if cfg.tx_tone != 0 {
            let _ = uwrite!(out, " T{}", cfg.tx_tone / 10);
        }
    }

    if show_loc {
        if let Some(here) = super::zones::here(store) {
            let g = super::lists::grid(here);
            let gb = g.as_bytes();
            let loc_slice = &gb[..gb.len().min(4)];
            if !out.is_empty() {
                out.push(b" ");
            }
            out.push(loc_slice);
        }
    }

    if !out.is_empty() {
        return out;
    }
    place_buf(got.and_then(|g| g.1), app.set.units)
}"""

old_draw_card = """fn draw_card(app: &mut App, lcd: &mut canvas::Band, cx: &Cx<impl ChannelStore>, s: u8) {"""
new_draw_card = """fn draw_card(app: &mut App, lcd: &mut canvas::Band, cx: &Cx<impl ChannelStore>, s: u8) {
    super::qmenu::vantrix_note_batt(cx.dev.battery_mv);
    if vantrix_smeter_on() && s == app.active {
        let lv = &cx.live.slots[s as usize];
        if lv.squelch_open {
            let mut sm_buf = Buf::<16>::new();
            let s_unit = (((lv.rssi + 127).max(0) as u16) / 6).min(9);
            if lv.rssi > -73 {
                let over = ((lv.rssi + 73).max(0) as u16).min(60);
                let _ = uwrite!(sm_buf, "S9+{} {}dB", over, lv.rssi);
            } else {
                let _ = uwrite!(sm_buf, "S{} {}dBm", s_unit, lv.rssi);
            }
            let sy = card_top(s) + 2;
            w::field(lcd, 12, 110, sy, sy + 14, sy + 11, sm_buf.as_bytes(), &w::st(&UI_12B, AMBER, BG, Align::Left));
        }
    }"""

old_digit = """            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""
new_digit = """            (Key::Digit(0), Long) => super::qmenu::vantrix_open(app),
            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""

assert old_place in hsrc and old_place_fn in hsrc and old_digit in hsrc and old_draw_card in hsrc, "Expected hooks not found in screens/home.rs"
hsrc = (
    hsrc.replace(old_place, new_place, 1)
    .replace(old_place_fn, new_place_fn, 1)
    .replace(old_digit, new_digit, 1)
    .replace(old_draw_card, new_draw_card, 1)
)
hpath.write_text(hsrc, encoding="utf-8", newline="\n")
print("  -> screens/home.rs patched successfully.")
### END_PATCH_VANTRIX_PY ###
#>
