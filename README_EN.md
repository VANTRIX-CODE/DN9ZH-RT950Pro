# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Locator HUD (How-To)

> **Disclaimer ("As Is" / No Warranty):**  
> This guide, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, legal compliance, or any other consequences—nothing at all.

This guide walks through the complete workflow for embedding a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** and a **toggleable Maidenhead locator & target bearing HUD** into the **Ferrite Firmware** for the **Radtel RT-950 Pro**—including automated setup on a fresh PC (Linux or Windows), full SPI flash backup, image conversion, firmware compilation, and flashing.

---

## Why 16-Bit RGB565 in MCU Flash Instead of `logo.bin`?

| Feature | Standard `logo.bin` (SPI Partition) | This Solution (`logo_rgb565.bin` in MCU Flash) |
| :--- | :--- | :--- |
| **Storage Location** | External SPI flash partition (`0x240000`) | Embedded in MCU main flash (`APP_MAX = 1012 KB`) |
| **Size Limit** | **32 KB** (hard partition limit) | Up to **96 KB** RLE-compressed |
| **Color Depth** | Heavily quantized (often 16–32 colors) | **True 16-bit RGB565 (65,536 colors)** |
| **Sharpness** | Requires blur/smoothing; small text smears | **Pixel-accurate / lossless**; crisp text and edges |

---

## Additional Feature: Toggleable Maidenhead Locator & Target Bearing HUD

Both setup scripts automatically integrate a toggleable **Maidenhead Grid Locator & Bearing HUD** directly into the home screen (`crates/ferrite-app/src/screens/home.rs`):

- **Toggle On / Off:** Press and hold **`0`** (~1 second) on the main home screen. A toast notification confirms **`Locator & Bearing: ON`** or **`OFF`**.
- **What It Displays:** When a GPS fix is active or a *Fixed position* is configured, the top-right corner of the active slot card displays your live **6-character Maidenhead grid square** (e.g., `JO31aa`) along with the **compass bearing** (`N`, `NE`, `E`, `SE`, `S`, `SW`, `W`, `NW`) to the active channel's coordinates or your configured target position—including in VFO mode.
- **Zero Key Conflicts:** Disabled by default at boot; keypad lock (hold `#`), the quick menu (hold `*`), and all PTT keys remain completely untouched.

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
