# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen

🇩🇪 **[Deutsche Dokumentation (`README_DE.md`)](README_DE.md)** · 🇬🇧 **[English Documentation (`README_EN.md`)](README_EN.md)**
<p align="center">
  <img width="320" alt="RT-950 Pro Bootscreen" src="https://github.com/user-attachments/assets/bbb77bcc-3767-4eb7-b3e3-87f4c72096da" />
</p>
---

## Ein automatisierter Workflow, um die „Ferrite“-Firmware mit einem Custom Boot Screen direkt über eine Stock- oder eine andere Custom-Firmware auf das Radtel RT-950 Pro zu flashen. Verfügbar für Windows 11 und Ubuntu.
## An automated workflow to flash the "Ferrite" firmware witch a custom boot screen onto the Radtel RT-950 Pro directly over a stock or another custom firmware. Available for Windows 11 and Ubuntu.

---

## 🇩🇪 Kurzbeschreibung

Vollautomatischer Setup-, Backup-, Build- und Flash-Workflow, um die **Ferrite Firmware** inklusive eines eigenen **240 × 320 Pixel Vollbild-Startbildschirms** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** direkt über eine Stock- oder Custom-Firmware auf das **Radtel RT-950 Pro** zu flashen.

- **Direkt-Flash über Stock- oder Custom-Firmware:** Automatisiert den kompletten Übergang von der Werks- oder einer bestehenden Custom-Firmware auf Ferrite unter **Windows 11** und **Ubuntu**.
- **Verlustfreie Vollbild-Grafik:** Speichert das per PackBits-RLE komprimierte 16-Bit-RGB565-Bild (`logo_rgb565.bin`) direkt im MCU-Haupt-Flash (bis zu 96 KB) und umgeht so das 32-KB-Limit der SPI-Partition `logo.bin`.
- **Für frische Rechner (Linux & Windows):** Eigenständige Skripte (`rt950_complete_setup_backup_flash.sh` und `rt950_complete_setup_backup_flash.ps1`) installieren automatisch Git, Python, Rust (`thumbv7em-none-eabihf`) und alle benötigten Pakete.
- **Verifiziertes Voll-Backup:** Liest vor dem Flashen den kompletten SPI-Flash (`radio_spi_backup.bin` inkl. Kalibrierungssektor `0xF000`) sowie den MCU-Marker (`marker.bin`) aus, konvertiert das Bild, kompiliert `ferrite-tx.ffw` und flasht das Gerät.

👉 **Ausführliche Schritt-für-Schritt-Anleitung, Voraussetzungen und Troubleshooting:** **[`README_DE.md`](README_DE.md)**

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Dieses Repository, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Das Ändern und Flashen der Firmware erfolgt ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust oder sonstige Schäden – für gar nichts.

---

## 🇬🇧 Overview

Automated setup, backup, build, and flash workflow for flashing the **Ferrite Firmware** with a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** onto the **Radtel RT-950 Pro** directly over a stock or another custom firmware.

- **Direct Flash Over Stock or Custom Firmware:** Automates the complete migration from stock or an existing custom firmware to Ferrite on **Windows 11** and **Ubuntu**.
- **Lossless Fullscreen Graphics:** Stores a PackBits-RLE compressed 16-bit RGB565 image (`logo_rgb565.bin`) directly in the MCU main flash (up to 96 KB), bypassing the 32 KB SPI `logo.bin` limit for pixel-accurate sharpness.
- **Fresh-PC Ready (Linux & Windows):** Self-contained scripts (`rt950_complete_setup_backup_flash.sh` and `rt950_complete_setup_backup_flash.ps1`) automatically install Git, Python, Rust (`thumbv7em-none-eabihf`), and required libraries.
- **Verified Full Radio Backup:** Dumps and validates the complete SPI flash (`radio_spi_backup.bin`, incl. calibration sector `0xF000`) and MCU marker sector (`marker.bin`) before compiling and flashing `ferrite-tx.ffw`.

👉 **Full step-by-step instructions, prerequisites, and troubleshooting:** **[`README_EN.md`](README_EN.md)**

> **Disclaimer ("As Is" / No Warranty):**  
> This repository, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, or any other consequences—nothing at all.

## Quick Steps

### Windows (PowerShell)

1. **PowerShell öffnen:** Drücke `Win + X` und wähle **Terminal** oder **PowerShell**.
2. **Skript herunterladen:**
   ```powershell
   Invoke-WebRequest -Uri "[https://raw.githubusercontent.com/VANTRIX-CODE/DN9ZH-RT950Pro/main/rt950_complete_setup_backup_flash-v4.ps1](https://raw.githubusercontent.com/VANTRIX-CODE/DN9ZH-RT950Pro/main/rt950_complete_setup_backup_flash-v4.ps1)" -OutFile ".\rt950_complete_setup_backup_flash-v4.ps1"
   ```
3. **Skript ausführen:**
   ```powershell
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
   .\rt950_complete_setup_backup_flash-v4.ps1
   ```
4. **Zweiten Befehl ausführen (z. B. Bild konvertieren und flashen):**
   ```powershell
   .\rt950_complete_setup_backup_flash-v4.ps1 -ImagePath ".\bootscreen.png" -Flash
   ```

---

### Linux (Bash)

1. **Terminal öffnen** und in dein Arbeitsverzeichnis wechseln:
   ```bash
   cd ~ && mkdir -p rt950-work && cd rt950-work
   ```
2. **Skript herunterladen:**
   ```bash
   curl -fsSL "[https://raw.githubusercontent.com/VANTRIX-CODE/DN9ZH-RT950Pro/main/rt950_complete_setup_backup_flash.sh](https://raw.githubusercontent.com/VANTRIX-CODE/DN9ZH-RT950Pro/main/rt950_complete_setup_backup_flash.sh)" -o rt950_complete_setup_backup_flash.sh
   ```
3. **Skript ausführbar machen und ausführen:**
   ```bash
   chmod +x rt950_complete_setup_backup_flash.sh
   ./rt950_complete_setup_backup_flash.sh
   ```
4. **Zweiten Befehl ausführen (z. B. Bild konvertieren und flashen):**
   ```bash
   ./rt950_complete_setup_backup_flash.sh --image ./bootscreen.png --flash
   ```
