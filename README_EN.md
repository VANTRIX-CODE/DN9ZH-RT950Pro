# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Vantrix Field Menu (How-To)

> **Disclaimer ("As Is" / No Warranty):**  
> This guide, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, legal compliance, or any other consequences—nothing at all.

This guide walks through the complete workflow (**Vantrix-HamPack950**, Repo: `VANTRIX-CODE/DN9ZH-RT950Pro`, Author: **Vantrix (`DN9ZH`) Heiko Zschenderlein**) for embedding a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** and the **8-row "Vantrix" Field & Emergency Menu** into the **Ferrite Firmware** for the **Radtel RT-950 Pro**—including automated setup on a fresh PC (Linux or Windows), full SPI flash backup, extended channel/zone cloning, image conversion, firmware compilation, and flashing.

---

## Why 16-Bit RGB565 in MCU Flash Instead of `logo.bin`?

| Feature | Standard `logo.bin` (SPI Partition) | This Solution (`logo_rgb565.bin` in MCU Flash) |
| :--- | :--- | :--- |
| **Storage Location** | External SPI flash partition (`0x240000`) | Embedded in MCU main flash (`APP_MAX = 1012 KB`) |
| **Size Limit** | **32 KB** (hard partition limit) | Up to **96 KB** RLE-compressed |
| **Color Depth** | Heavily quantized (often 16–32 colors) | **True 16-bit RGB565 (65,536 colors)** |
| **Sharpness** | Requires blur/smoothing; small text smears | **Pixel-accurate / lossless**; crisp text and edges |
| **Preview** | None | Automatic 240×320 PNG preview (`bootscreen_preview.png`) |

---

## Additional Feature: The 8-Row "Vantrix" Field & Emergency Menu

Both setup scripts automatically integrate the high-contrast **8-row Vantrix Menu** (`Vantrix   DN9ZH` header, **AMBER** selector bar) directly into the home screen (`crates/ferrite-app/src/screens/qmenu.rs` and `home.rs`):

- **Open & Navigate:** Press and hold **`0`** (~1 second) on the main home screen. Navigate with **`▲` / `▼`** or the **rotary knob**, and toggle options with **`MENU`**, **`◀`**, or **`▶`**. All persistent toggles are stored in internal flash (`settings.rs` & `persist.rs`).
- **Menu Items in Detail:**
  1. **Bootscreen (`RGB565` ↔ `Owner`):** Persistently toggles `app.set.boot_card` in flash (synced 1:1 with `MENU 0 7 3 3`).
  2. **Locator HUD (`OFF` ↔ `ON`):** Displays the live Maidenhead grid locator (`JO31`) in the top-right slot badge when GPS is active.
  3. **Relay Info (`OFF` ↔ `ON`):** Displays repeater offset (`-7.6M`, `-600k`, `SMP`, `SPL`) and TX CTCSS/DCS tone (`T...`) in the slot badge.
  4. **S-Meter dBm (`OFF` ↔ `ON`):** Displays combined S-unit and dBm signal report (`S9+...` / `S... dBm`) at the top-left of the active slot card when squelch opens.
  5. **Field Watch (`OFF` → `15m` → `30m` → `60m`):** Monitors keypad, knob, and PTT activity; displays `Vantrix Watch: Check-In Due!` when the interval expires.
  6. **EMCOM 1-Tap (`OFF` ↔ `ACTIVE`):** One-tap emergency profile—switches the active slot to high TX power (`HIGH`), enables `Field Watch` (`15m`), and confirms with `EMCOM 1-Tap: HIGH PWR + Watch`.
  7. **Reverse (`OFF` ↔ `ON`):** Instantly swaps RX and TX frequencies on the active slot (e.g., to check repeater input directly).
  8. **Battery (`x.xxV` Live):** Real-time battery voltage readout in volts with automatic low-voltage alert below `6.80V` (`Batt Low: < 6.80V Field Alert`).
- **Non-Overlapping HUD Layout:** `S-Meter dBm` renders at the top-left of the active slot card, while `Relay Info` and `Locator HUD` are combined side-by-side inside the right-hand slot badge.
- **Zero Key Conflicts:** Keypad lock (hold `#`), the Ferrite quick menu (hold `*`), and all PTT keys remain completely untouched.

---

## Additional Feature: Extended Channel & Zone Export / Clone (`tools/vantrix_clone.py`)

Both scripts generate and invoke `tools/vantrix_clone.py` via `ferrite_link`:

- **Export:** Reads all zones (`zone ...`), channels (`ch ...`), and extended link sections (`info`, `set`, `pos`, `wp`, `quick`) from the radio, saving both a structured **`.vxclone.json`** bundle (with timestamp, radio build, and counts) and a human-readable **`.dump`** file.
- **Clone / Import:** Writes saved `.vxclone.json` or `.dump` bundles line-by-line to the same or another RT-950 Pro while preserving existing channels/zones not present in the bundle. Supports `--dry-run` / `-DryRun` pre-flight validation.

---

## Prerequisites

### Hardware
- **Transceiver:** Radtel RT-950 Pro (charged battery or external power supply)
- **Programming Cable:** USB serial programming cable (CH340, CP2102, or FTDI)
- **Computer:** Ubuntu/Debian Linux or Windows 10/11 with internet access (for the initial download of build tools and the Git repository)

### Source Image
- **Supported Formats:** `.png`, `.jpg`, `.jpeg`, or `.bmp`
- **Resolution:** **240 × 320 pixels** (portrait, 3:4 aspect ratio) is ideal. Any other resolution is automatically scaled using a high-quality Lanczos filter.
- **Scaling Modes:**
  - `fill` *(default)*: Fills the entire 240×320 screen (center-cropped if aspect ratios differ).
  - `fit`: Fits the entire image inside 240×320 without cropping, padding margins with pure black (`#000000`).

---

## Quick Start (Fully Automated Scripts)

Both scripts are self-contained and designed to run on a **completely fresh machine**. They automatically install all required dependencies and guide you through all 9 steps.

### Option A: Linux (Ubuntu / Debian)
```bash
chmod +x ~/rt950_complete_setup_backup_flash.sh
~/rt950_complete_setup_backup_flash.sh
```

**Additional CLI flags on Linux:**
```bash
# Specify bootscreen image and scaling mode directly
./rt950_complete_setup_backup_flash.sh ~/Pictures/boot.png fill

# Build only + create release archive (without flashing)
./rt950_complete_setup_backup_flash.sh --build-only --release-zip

# Flash an already compiled target/ferrite-tx.ffw directly
./rt950_complete_setup_backup_flash.sh --flash-only

# Export / clone channels & zones in Extended format
./rt950_complete_setup_backup_flash.sh --export-channels ~/backups/rt950_channels.vxclone.json
./rt950_complete_setup_backup_flash.sh --import-channels ~/backups/rt950_channels.vxclone.json --dry-run
./rt950_complete_setup_backup_flash.sh --import-channels ~/backups/rt950_channels.vxclone.json

# Restore verified SPI flash backup
./rt950_complete_setup_backup_flash.sh --restore-backup
```

### Option B: Windows 10 / 11 (PowerShell)
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force
.\rt950_complete_setup_backup_flash.ps1
```

**Additional CLI flags on Windows:**
```powershell
# Specify bootscreen image and scaling mode directly
.\rt950_complete_setup_backup_flash.ps1 -ImagePath "C:\Images\boot.png" -Mode fill

# Build only + create release ZIP (without flashing)
.\rt950_complete_setup_backup_flash.ps1 -BuildOnly -ReleaseZip

# Flash an already compiled target/ferrite-tx.ffw directly
.\rt950_complete_setup_backup_flash.ps1 -FlashOnly

# Export / clone channels & zones in Extended format
.\rt950_complete_setup_backup_flash.ps1 -ExportChannels "C:\Backups\rt950_channels.vxclone.json"
.\rt950_complete_setup_backup_flash.ps1 -ImportChannels "C:\Backups\rt950_channels.vxclone.json" -DryRun
.\rt950_complete_setup_backup_flash.ps1 -ImportChannels "C:\Backups\rt950_channels.vxclone.json"

# Restore verified SPI flash backup
.\rt950_complete_setup_backup_flash.ps1 -RestoreBackup
```

---

## Generated Backups & Artifacts

All backups are stored under `~/ferrite-backups` (or `%USERPROFILE%\ferrite-backups`):

- `radio_spi_backup.bin`: Verified full SPI flash backup (validated at calibration sector `0xF000`).
- `marker.bin`: 16-byte MCU marker sector (`0x080F0000`).
- `vantrix_profile.json`: Remembers your last bootscreen image path, scaling mode, and serial port.
- `session_<YYYYMMDD_HHMMSS>/`: Archives original source files (`.orig`), `logo_rgb565.bin`, `bootscreen_preview.png`, and the compiled `ferrite-tx-<timestamp>.ffw`.