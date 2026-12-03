# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen (How-To)

> **Disclaimer ("As Is" / No Warranty):**  
> This guide, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, legal compliance, or any other consequences—nothing at all.

This guide walks through the complete workflow for embedding a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** into the **Ferrite Firmware** for the **Radtel RT-950 Pro**—including automated setup on a fresh PC (Linux or Windows), full SPI flash backup, image conversion, firmware compilation, and flashing.

---

## Why 16-Bit RGB565 in MCU Flash Instead of `logo.bin`?

| Feature | Standard `logo.bin` (SPI Partition) | This Solution (`logo_rgb565.bin` in MCU Flash) |
| :--- | :--- | :--- |
| **Storage Location** | External SPI flash partition (`0x240000`) | Embedded in MCU main flash (`APP_MAX = 1012 KB`) |
| **Size Limit** | **32 KB** (hard partition limit) | Up to **96 KB** RLE-compressed |
| **Color Depth** | Heavily quantized (often 16–32 colors) | **True 16-bit RGB565 (65,536 colors)** |
| **Sharpness** | Requires blur/smoothing; small text smears | **Pixel-accurate / lossless**; crisp text and edges |

---

## Prerequisites

### Hardware
* **Transceiver:** Radtel RT-950 Pro (charged battery or external power supply)
* **Programming Cable:** USB serial programming cable (CH340, CP2102, or FTDI)
* **Computer:** Ubuntu/Debian Linux or Windows 10/11 with internet access (for the initial download of build tools and the Git repository)

### Source Image
* **Supported Formats:** `.png`, `.jpg`, `.jpeg`, or `.bmp`
* **Resolution:** **240 × 320 pixels** (portrait, 3:4 aspect ratio) is ideal. Any other resolution is automatically scaled using a high-quality Lanczos filter.
* **Scaling Modes:**
  * `fill` *(default)*: Fills the entire 240×320 screen (center-cropped if aspect ratios differ).
  * `fit`: Fits the entire image inside 240×320 without cropping, padding margins with pure black (`#000000`).

---

## Quick Start (Fully Automated Scripts)

Both scripts are self-contained and designed to run on a **completely fresh machine**. They automatically install all required dependencies and guide you through all 9 steps.

### Option A: Linux (Ubuntu / Debian)
```bash
chmod +x ~/rt950_complete_setup_backup_flash.sh
~/rt950_complete_setup_backup_flash.sh
```
*(Optional with CLI arguments: `~/rt950_complete_setup_backup_flash.sh ~/Downloads/my_logo.jpg fill`)*

### Option B: Windows 10 / 11 (PowerShell)
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
& "$env:USERPROFILE\Downloads\rt950_complete_setup_backup_flash-v4.ps1"
```
*(Optional with an explicit COM port: `& "$env:USERPROFILE\Downloads\rt950_complete_setup_backup_flash-v4.ps1" -Port COM3`)*

---

## All 9 Steps in Detail

### Step 1: Manual Inputs & Parameters
When launched without arguments, the script prompts for:
1. **Bootscreen Image Path:** Any `.png`, `.jpg`, `.jpeg`, or `.bmp` file (quotes from drag-and-drop are stripped automatically).
2. **Scaling Mode:** `fill` (fullscreen crop) or `fit` (letterboxed/pillarboxed with black bars).
3. **Git Repository URL:** URL of the Ferrite firmware repository (automatically detected from `origin` if a local clone already exists).

---

### Step 2: Installing System Tools & Configuring Serial Permissions
* **On Linux (`apt-get`):**
  * Installs `git`, `curl`, `build-essential`, `pkg-config`, `libudev-dev`, `binutils-arm-none-eabi`, `usbutils`, `python3`, `python3-venv`, and `python3-pip`.
  * Adds your user account to the `dialout` group for serial access to `/dev/ttyUSB*` and `/dev/ttyACM*`.
* **On Windows (`winget`):**
  * Installs **Git for Windows** (including *Git Bash* required by `tools/mkbtf.sh`), **Python 3.12**, and the **ARM GNU Embedded Toolchain** if missing.
  * Filters out Microsoft Store app execution aliases (`WindowsApps`) to avoid placeholder stub errors (exit code 49).

---

### Step 3: Installing the Rust Toolchain & Embedded ARM Target
1. Checks for `rustup` and installs the latest stable Rust toolchain if not present:
   * **Linux:** Standard host toolchain via `sh.rustup.rs`.
   * **Windows:** Standalone `x86_64-pc-windows-gnu` host (avoids installing multi-gigabyte Visual Studio C++ Build Tools).
2. Installs the ARM Cortex-M4F target and LLVM binary utilities:
   ```bash
   rustup target add thumbv7em-none-eabihf
   rustup component add llvm-tools-preview
   ```

---

### Step 4: Cloning / Updating the Ferrite Firmware Repository
* If `~/ferrite-build` (Linux) or `%USERPROFILE%\ferrite-build` (Windows) does not exist yet, the script clones the repository.
* If a clone already exists, it runs `git fetch`, `git reset --hard`, and `git clean -fd` to guarantee a clean upstream tree without leftover patches.

---

### Step 5: Setting Up an Isolated Python Virtual Environment (`.venv`)
1. Creates a dedicated virtual environment in `.venv` inside the build directory.
2. Installs the required Python packages:
   * `Pillow` (image resizing and pixel extraction)
   * `pyserial` (serial reader and flasher communication)
3. **Windows Only:** Creates `python3.exe` and a Python-based `shasum` shim inside `.venv\Scripts` so `tools/mkbtf.sh` runs cleanly inside *Git Bash*.

---

### Step 6: Reading & Verifying a Full Radio SPI Flash Backup
Before modifying or flashing any firmware, the script ensures a verified full-chip backup is saved under `~/ferrite-backups/` (Linux) or `%USERPROFILE%\ferrite-backups\` (Windows):

1. **Existing Backup Validation:** Searches for a valid 2 MB, 4 MB, or 8 MB `radio_spi_backup.bin` and verifies:
   * The **calibration sector (`0xF000`, 4 KB)** is populated (neither all `0xFF` nor all `0x00`).
   * No pending stock update header (`0x5AA5` / `0xA55A`) is present at `0x300000`.
2. **First-Time Backup Readout (if no backup exists yet):**
   * Compiles the minimal reader firmware (`tools/mkbtf.sh reader` → `target/ferrite-reader.btf`).
   * Flashes the `Backup Reader` image onto the powered-on RT-950 Pro.
   * Reads the **16-byte stock MCU marker sector** at `0x080F0000` over the 115200-baud reader console (`mdump 0x080F0000 16` → `marker.bin`).
   * Switches to **`500000` baud** (with automatic fallback to `115200` baud), completes the `FDS1` / `FDOK` handshake, and dumps the entire SPI flash chip block-by-block with per-block CRC32 checks and a final whole-chip CRC32 verification (`radio_spi_backup.bin`).

---

### Step 7: Converting the Bootscreen to Lossless 16-Bit RGB565
The conversion script `tools/mk_bootscreen.py` generates `crates/ferrite-ui/src/logo_rgb565.bin`:
1. Resizes the input image to **240 × 320 pixels** using Lanczos resampling (`fill` or `fit`).
2. Converts each pixel into native **16-bit RGB565** (`5-bit Red`, `6-bit Green`, `5-bit Blue`), clamping near-black pixels (`R, G, B < 10`) to pure `0x0000`.
3. Compresses the pixel stream losslessly using **16-bit PackBits RLE** prefixed with the `RGB5` magic header and 32-bit payload length.
4. Verifies that the output fits within the **96,000-byte** MCU flash budget (automatically falling back to RGB555 or RGB444 without blurring if an unusually noisy photo exceeds the budget).

---

### Step 8: Patching Firmware UI & Compiling (`ferrite-tx.ffw`)
1. **Replaces `crates/ferrite-ui/src/logo.rs`:** Embeds `logo_rgb565.bin` via `include_bytes!` and adds `draw_fullscreen()`, which decodes the RLE stream row-by-row (`240`-pixel buffer) directly to the LCD panel.
2. **Patches `crates/ferrite-ui/src/boot.rs`:** Routes the boot screen renderer to `draw_fullscreen()` whenever an `RGB5` fullscreen asset is present and skips the default boot animation.
3. **Compiles & Packages:**
   ```bash
   bash tools/mkbtf.sh tx
   ```
   Runs static RAM and stack checks (`slowcheck: ok`, `stackcheck: ok`) and produces `target/ferrite-tx.ffw`.

---

### Step 9: Flashing Custom Firmware with the Verified SPI Backup
1. Closes any running *Ferrite Console* instances to release the serial port.
2. If the radio is still in `Backup Reader` mode from Step 6, automatically sends `reboot` to enter the bootloader.
3. Flashes the compiled firmware alongside the verified SPI backup:
   ```bash
   python tools/flash.py <PORT> target/ferrite-tx.ffw --backup radio_spi_backup.bin --dev-unsigned --progress
   ```
4. Once flashing reaches `100%`, the RT-950 Pro reboots automatically and displays your **16-bit RGB565 fullscreen bootscreen**.

---

## Backup Directory Layout & Updating Later

All backups and session artifacts are stored under `~/ferrite-backups/` (Linux) or `%USERPROFILE%\ferrite-backups\` (Windows):

```text
ferrite-backups/
├── radio_spi_backup.bin        # Permanent full SPI flash backup (including 0xF000 calibration)
├── marker.bin                  # 16-byte MCU marker sector (0x080F0000) for stock restoration
└── session_YYYYMMDD_HHMMSS/    # Per-run archive
    ├── logo.rs.orig            # Original source file
    ├── boot.rs.orig            # Original source file
    ├── logo_rgb565.bin         # Generated RGB565 bootscreen binary
    └── ferrite-tx-*.ffw        # Compiled firmware package
```

### Changing the Bootscreen Later
Run the same script again with a new image file. Because `radio_spi_backup.bin` is already saved and verified on disk, **Step 6 is skipped automatically**, and the script immediately converts the new image, recompiles, and flashes.

---

## Troubleshooting

* **Port Busy / "Access is denied":** Close *Ferrite Console* or any serial terminal program before running the script.
* **Ubuntu reports `[[: not found`:** The script was invoked with `sh` instead of `bash`. Run it with `bash ~/rt950_complete_setup_backup_flash.sh`.
* **Bootloader does not respond during flashing:** When `waiting up to 30 s for the bootloader...` appears, turn the radio off and back on using the power/volume knob.
