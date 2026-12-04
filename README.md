# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Locator HUD
  
🇩🇪 **[Deutsche Dokumentation (`README_DE.md`)](README_DE.md)** · 🇬🇧 **[English Documentation (`README_EN.md`)](README_EN.md)**
<p align="center">
  <img width="320" alt="RT-950 Pro Bootscreen" src="https://github.com/user-attachments/assets/bbb77bcc-3767-4eb7-b3e3-87f4c72096da" />
</p>

---

## Ein automatisierter Workflow, um die „Ferrite“-Firmware mit Custom Bootscreen & umschaltbarem Maidenhead-Locator-/Peilungs-HUD direkt über eine Stock- oder Custom-Firmware auf das Radtel RT-950 Pro zu flashen. Verfügbar für Windows 11 und Ubuntu.
## An automated workflow to flash the "Ferrite" firmware with a custom bootscreen & toggleable Maidenhead locator/bearing HUD onto the Radtel RT-950 Pro directly over a stock or custom firmware. Available for Windows 11 and Ubuntu.

---

## 🇩🇪 Kurzbeschreibung

Vollautomatischer Setup-, Backup-, Build- und Flash-Workflow, um die **Ferrite Firmware** inklusive eines eigenen **240 × 320 Pixel Vollbild-Startbildschirms** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** sowie einem **umschaltbaren Maidenhead-Locator- & Peilungs-HUD** direkt über eine Stock- oder Custom-Firmware auf das **Radtel RT-950 Pro** zu flashen.

- **Direkt-Flash über Stock- oder Custom-Firmware:** Automatisiert den kompletten Übergang von der Werks- oder einer bestehenden Custom-Firmware auf Ferrite unter **Windows 11** und **Ubuntu**.
- **Verlustfreie Vollbild-Grafik:** Speichert das per PackBits-RLE komprimierte 16-Bit-RGB565-Bild (`logo_rgb565.bin`) direkt im MCU-Haupt-Flash (bis zu 96 KB) und umgeht so das 32-KB-Limit der SPI-Partition `logo.bin`.
- **Umschaltbares Locator- & Peilungs-HUD (Taste `0` lang):** Zeigt auf dem Hauptbildschirm bei aktivem GPS oder hinterlegter *Fixed position* oben rechts auf der aktiven Slot-Karte den eigenen **6-stelligen Maidenhead-Locator** (z. B. `JO31aa`) samt **Himmelsrichtung** zum Kanal- oder Festpunkt-Ziel an (auch im VFO-Modus). Standardmäßig beim Einschalten deaktiviert; wird durch langes Drücken von **`0`** ein- und ausgeschaltet (`Locator & Bearing: ON` / `OFF`).
<p align="center">
  <img width="297" height="182" alt="image" src="https://github.com/user-attachments/assets/61ea512c-4e7c-4be5-85bb-eef4b80e9192" />
</p>
- **Für frische Rechner (Linux & Windows):** Eigenständige Skripte (`rt950_complete_setup_backup_flash.sh` und `rt950_complete_setup_backup_flash.ps1`) installieren automatisch Git, Python, Rust (`thumbv7em-none-eabihf`) und alle benötigten Pakete.
- **Verifiziertes Voll-Backup:** Liest vor dem Flashen den kompletten SPI-Flash (`radio_spi_backup.bin` inkl. Kalibrierungssektor `0xF000`) sowie den MCU-Marker (`marker.bin`) aus, konvertiert das Bild, kompiliert `ferrite-tx.ffw` und flasht das Gerät.

👉 **Ausführliche Schritt-für-Schritt-Anleitung, Voraussetzungen und Troubleshooting:** **[`README_DE.md`](README_DE.md)**

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Dieses Repository, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Das Ändern und Flashen der Firmware erfolgt ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust oder sonstige Schäden – für gar nichts.

---

## 🇬🇧 Overview

Automated setup, backup, build, and flash workflow for flashing the **Ferrite Firmware** with a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** and a **toggleable Maidenhead locator & target bearing HUD** onto the **Radtel RT-950 Pro** directly over a stock or custom firmware.

- **Direct Flash Over Stock or Custom Firmware:** Automates the complete migration from stock or an existing custom firmware to Ferrite on **Windows 11** and **Ubuntu**.
- **Lossless Fullscreen Graphics:** Stores a PackBits-RLE compressed 16-bit RGB565 image (`logo_rgb565.bin`) directly in the MCU main flash (up to 96 KB), bypassing the 32 KB SPI `logo.bin` limit for pixel-accurate sharpness.
- **Toggleable Locator & Bearing HUD (Hold `0`):** Displays your live **6-character Maidenhead grid square** (e.g., `JO31aa`) and **compass bearing** (`N`, `NE`, `E`, `SE`, `S`, `SW`, `W`, `NW`) to the active channel or configured *Fixed position* on the top-right of the active slot card — including in VFO mode. Off by default at boot; press and hold **`0`** (~1 s) on the home screen to toggle (`Locator & Bearing: ON` / `OFF`).
<p align="center">
 <img width="297" height="182" alt="image" src="https://github.com/user-attachments/assets/5979f315-1704-4d96-ba63-1b912795bb66" />
</p>

- **Fresh-PC Ready (Linux & Windows):** Self-contained scripts (`rt950_complete_setup_backup_flash.sh` and `rt950_complete_setup_backup_flash.ps1`) automatically install Git, Python, Rust (`thumbv7em-none-eabihf`), and required libraries.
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
