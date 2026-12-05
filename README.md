# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Vantrix Field Menu
  
🇩🇪 **[Deutsche Dokumentation (`README_DE.md`)](README_DE.md)** · 🇬🇧 **[English Documentation (`README_EN.md`)](README_EN.md)** · 📦 **Repo:** `VANTRIX-CODE/DN9ZH-RT950Pro` · **Author:** Vantrix (`DN9ZH`) Heiko Zschenderlein
<p align="center">
  <img width="320" alt="RT-950 Pro Bootscreen" src="https://github.com/user-attachments/assets/bbb77bcc-3767-4eb7-b3e3-87f4c72096da" />
</p>

---

## Ein automatisierter Workflow, um die „Ferrite“-Firmware mit Custom Bootscreen, 8-Zeilen-Vantrix-Feld- & Notfunk-Menü sowie Extended-Kanal-/Zonen-Klon direkt über eine Stock- oder Custom-Firmware auf das Radtel RT-950 Pro zu flashen. Verfügbar für Windows 11 und Ubuntu.
## An automated workflow to flash the "Ferrite" firmware with a custom bootscreen, 8-row Vantrix Field & Emergency Menu, and extended channel/zone cloning onto the Radtel RT-950 Pro directly over a stock or custom firmware. Available for Windows 11 and Ubuntu.

---

## 🇩🇪 Kurzbeschreibung

Vollautomatischer Setup-, Backup-, Build-, Klon- und Flash-Workflow (**Vantrix-HamPack950**), um die **Ferrite Firmware** inklusive eines eigenen **240 × 320 Pixel Vollbild-Startbildschirms** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** sowie dem **8-Zeilen-„Vantrix“-Feld- & Notfunk-Menü** direkt über eine Stock- oder Custom-Firmware auf das **Radtel RT-950 Pro** zu flashen.

- **Direkt-Flash über Stock- oder Custom-Firmware:** Automatisiert den kompletten Übergang von der Werks- oder einer bestehenden Custom-Firmware auf Ferrite unter **Windows 11** und **Ubuntu**.
- **Verlustfreie Vollbild-Grafik:** Speichert das per PackBits-RLE komprimierte 16-Bit-RGB565-Bild (`logo_rgb565.bin`) direkt im MCU-Haupt-Flash (bis zu 96 KB), umgeht so das 32-KB-Limit der SPI-Partition `logo.bin` und erstellt automatisch eine 240×320-Vorschau (`bootscreen_preview.png`).
- **8-Zeilen-„Vantrix“-Feld- & Notfunk-Menü (Taste `0` lang):** Öffnet auf dem Hauptbildschirm durch langes Drücken von **`0`** das kontraststarke Vantrix-Menü (`Vantrix   DN9ZH`, Auswahlbalken in **AMBER**, Navigation per `▲`/`▼` oder Drehknopf, Umschalten per `MENU`/`◀`/`▶`):
  1. **Bootscreen (`RGB565` ↔ `Owner`):** Schaltet `app.set.boot_card` dauerhaft im Flash um (1:1 synchron mit `MENU 0 7 3 3`).
  2. **Locator HUD (`OFF` ↔ `ON`):** Zeigt den aktuellen Maidenhead-Locator (`JO31`) rechts im Slot-Badge an (überlappungsfrei kombiniert mit Relay Info).
  3. **Relay Info (`OFF` ↔ `ON`):** Zeigt Relais-Ablage (`-7.6M`, `-600k`, `SMP`, `SPL`) und TX-Subton (`T...`) auf dem aktiven Slot.
  4. **S-Meter dBm (`OFF` ↔ `ON`):** Blendet bei offenem Squelch oben links auf der aktiven Slot-Karte den kombinierten Rapport (`S9+...` / `S... dBm`) ein.
  5. **Field Watch (`OFF` → `15m` → `30m` → `60m`):** Inaktivitäts-Check-In-Überwachung mit automatischer Erinnerung (`Vantrix Watch: Check-In Due!`).
  6. **EMCOM 1-Tap (`OFF` ↔ `ACTIVE`):** Notfunk-Sofortprofil – setzt hohe Sendeleistung (`HIGH`), aktiviert `Field Watch` (`15m`) und bestätigt per Einblendung.
  7. **Reverse (`OFF` ↔ `ON`):** Tauscht RX/TX-Frequenz auf dem aktiven Slot direkt um.
  8. **Battery (`7.84V`):** Live-Akkuspannung aus `dev.battery_mv` mit automatischer Unterspannungs-Warnung (`< 6.80V`).
<p align="center">
  <img width="297" height="182" alt="image" src="https://github.com/user-attachments/assets/61ea512c-4e7c-4be5-85bb-eef4b80e9192" />
</p>
- **Extended Kanal- & Zonen-Export / Klon (`tools/vantrix_clone.py`):** Exportiert Zonen, Kanäle, Link-Metadaten und Zusatzsektionen (`info`, `set`, `pos`, `wp`, `quick`) als `.vxclone.json` + `.dump` und klont sie inkl. Trockenlauf-Prüfung (`-DryRun` / `--dry-run`) auf das RT-950 Pro.
- **Für frische Rechner & Komfort-Workflow (Linux & Windows):** Eigenständige Skripte (`rt950_complete_setup_backup_flash.sh` und `rt950_complete_setup_backup_flash.ps1`) installieren automatisch Git, Python, Rust (`thumbv7em-none-eabihf`) und alle benötigten Pakete, merken sich das Nutzerprofil (`vantrix_profile.json`) und bieten Direkt-Flags für Nur-Build, Nur-Flash, Backup-Restore, Kanal-Export/-Klon und Release-ZIP.
- **Verifiziertes Voll-Backup:** Liest vor dem Flashen den kompletten SPI-Flash (`radio_spi_backup.bin` inkl. Kalibrierungssektor `0xF000`) sowie den MCU-Marker (`marker.bin`) aus, konvertiert das Bild, kompiliert `ferrite-tx.ffw` und flasht das Gerät.

👉 **Ausführliche Schritt-für-Schritt-Anleitung, Voraussetzungen und Troubleshooting:** **[`README_DE.md`](README_DE.md)**

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Dieses Repository, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Das Ändern und Flashen der Firmware erfolgt ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust oder sonstige Schäden – für gar nichts.

---

## 🇬🇧 Overview

Automated setup, backup, build, channel-cloning, and flash workflow (**Vantrix-HamPack950**) for flashing the **Ferrite Firmware** with a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** and the **8-row "Vantrix" Field & Emergency Menu** onto the **Radtel RT-950 Pro** directly over a stock or custom firmware.

- **Direct Flash Over Stock or Custom Firmware:** Automates the complete migration from stock or an existing custom firmware to Ferrite on **Windows 11** and **Ubuntu**.
- **Lossless Fullscreen Graphics:** Stores a PackBits-RLE compressed 16-bit RGB565 image (`logo_rgb565.bin`) directly in the MCU main flash (up to 96 KB), bypassing the 32 KB SPI `logo.bin` limit for pixel-accurate sharpness and generating a 240×320 PNG preview (`bootscreen_preview.png`).
- **8-Row "Vantrix" Field & Emergency Menu (Hold `0`):** Press and hold **`0`** (~1 s) on the home screen to open the high-contrast Vantrix menu (`Vantrix   DN9ZH` header, **AMBER** selector bar, navigate with `▲`/`▼` or rotary knob, toggle with `MENU`/`◀`/`▶`):
  1. **Bootscreen (`RGB565` ↔ `Owner`):** Flash-persistent toggle (`app.set.boot_card`, synced 1:1 with `MENU 0 7 3 3`).
  2. **Locator HUD (`OFF` ↔ `ON`):** Displays the live Maidenhead grid locator (`JO31`) in the slot badge without overlapping other HUD indicators.
  3. **Relay Info (`OFF` ↔ `ON`):** Displays repeater offset (`-7.6M`, `-600k`, `SMP`, `SPL`) and TX CTCSS/DCS tone (`T...`) on the active slot.
  4. **S-Meter dBm (`OFF` ↔ `ON`):** Displays combined S-unit and dBm signal report (`S9+...` / `S... dBm`) at the top-left of the active slot card when squelch opens.
  5. **Field Watch (`OFF` → `15m` → `30m` → `60m`):** Inactivity check-in timer with on-screen alert (`Vantrix Watch: Check-In Due!`).
  6. **EMCOM 1-Tap (`OFF` ↔ `ACTIVE`):** One-tap emergency profile setting high TX power (`HIGH`) and enabling `Field Watch` (`15m`).
  7. **Reverse (`OFF` ↔ `ON`):** Instant repeater input/output frequency reverse on the active slot.
  8. **Battery (`7.84V`):** Real-time battery voltage readout from `dev.battery_mv` with automatic low-voltage field alert (`< 6.80V`).
<p align="center">
 <img width="297" height="182" alt="image" src="https://github.com/user-attachments/assets/5979f315-1704-4d96-ba63-1b912795bb66" />
</p>

- **Extended Channel & Zone Export / Clone (`tools/vantrix_clone.py`):** Exports zones, channels, link metadata, and extended sections (`info`, `set`, `pos`, `wp`, `quick`) to `.vxclone.json` + `.dump` and clones them onto an RT-950 Pro with dry-run validation (`-DryRun` / `--dry-run`).
- **Fresh-PC Ready & Workflow Flags (Linux & Windows):** Self-contained scripts (`rt950_complete_setup_backup_flash.sh` and `rt950_complete_setup_backup_flash.ps1`) automatically install Git, Python, Rust (`thumbv7em-none-eabihf`), and required libraries, save user preferences (`vantrix_profile.json`), and provide CLI flags for build-only, flash-only, backup restore, channel export/import, and release ZIP packaging.
- **Verified Full Radio Backup:** Dumps and validates the complete SPI flash (`radio_spi_backup.bin`, incl. calibration sector `0xF000`) and MCU marker sector (`marker.bin`) before compiling and flashing `ferrite-tx.ffw`.

👉 **Full step-by-step instructions, prerequisites, and troubleshooting:** **[`README_EN.md`](README_EN.md)**

> **Disclaimer ("As Is" / No Warranty):**  
> This repository, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, or any other consequences—nothing at all.

---

## Quick Steps

### Windows (PowerShell)

1. **PowerShell öffnen:** Drücke `Win + X` und wähle **Terminal** oder **PowerShell**.

2. **Execution Policy konfigurieren:**
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force
   ```

3. **Skript starten:**
   ```powershell
   .\rt950_complete_setup_backup_flash.ps1
   ```

### Linux (Ubuntu / Debian)

1. **Ausführbar machen und starten:**
   ```bash
   chmod +x ./rt950_complete_setup_backup_flash.sh
   ./rt950_complete_setup_backup_flash.sh
   ```