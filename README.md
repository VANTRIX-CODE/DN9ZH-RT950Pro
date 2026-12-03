# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen

🇬🇧 **[English Documentation (`README_EN.md`)](README_EN.md)** · 🇩🇪 **[Deutsche Dokumentation (`README_DE.md`)](README_DE.md)**

---

## 🇬🇧 Overview

Automated setup, backup, build, and flash workflow for embedding a custom **240 × 320 pixel fullscreen bootscreen** in lossless **16-bit RGB565 color depth (65,536 colors)** into the **Ferrite Firmware** for the **Radtel RT-950 Pro**.

* **Lossless Fullscreen Graphics:** Stores a PackBits-RLE compressed 16-bit RGB565 image (`logo_rgb565.bin`) directly in the MCU main flash (up to 96 KB), bypassing the 32 KB SPI `logo.bin` limit for pixel-accurate sharpness.
* **Fresh-PC Ready (Linux & Windows):** Self-contained scripts (`rt950_complete_setup_backup_flash.sh` and `rt950_complete_setup_backup_flash-v4.ps1`) automatically install Git, Python, Rust (`thumbv7em-none-eabihf`), and required libraries.
* **Verified Full Radio Backup:** Dumps and validates the complete SPI flash (`radio_spi_backup.bin`, incl. calibration sector `0xF000`) and MCU marker sector (`marker.bin`) before compiling and flashing `ferrite-tx.ffw`.

👉 **Full step-by-step instructions, prerequisites, and troubleshooting:** **[`README_EN.md`](README_EN.md)**

> **Disclaimer ("As Is" / No Warranty):**  
> This repository, all scripts, and the provided code are distributed **"as is" without any warranty of any kind**, express or implied. Modifying and flashing firmware is done entirely at your own risk. I assume **no responsibility or liability whatsoever** for bricked radios, lost calibration data, hardware damage, data loss, or any other consequences—nothing at all.

---

## 🇩🇪 Kurzbeschreibung

Vollautomatischer Setup-, Backup-, Build- und Flash-Workflow, um einen eigenen **240 × 320 Pixel Vollbild-Startbildschirm** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** in die **Ferrite Firmware** für das **Radtel RT-950 Pro** einzubauen.

* **Verlustfreie Vollbild-Grafik:** Speichert das per PackBits-RLE komprimierte 16-Bit-RGB565-Bild (`logo_rgb565.bin`) direkt im MCU-Haupt-Flash (bis zu 96 KB) und umgeht so das 32-KB-Limit der SPI-Partition `logo.bin`.
* **Für frische Rechner (Linux & Windows):** Eigenständige Skripte (`rt950_complete_setup_backup_flash.sh` und `rt950_complete_setup_backup_flash-v4.ps1`) installieren automatisch Git, Python, Rust (`thumbv7em-none-eabihf`) und alle benötigten Pakete.
* **Verifiziertes Voll-Backup:** Liest vor dem Flashen den kompletten SPI-Flash (`radio_spi_backup.bin` inkl. Kalibrierungssektor `0xF000`) sowie den MCU-Marker (`marker.bin`) aus, konvertiert das Bild, kompiliert `ferrite-tx.ffw` und flasht das Gerät.

👉 **Ausführliche Schritt-für-Schritt-Anleitung, Voraussetzungen und Troubleshooting:** **[`README_DE.md`](README_DE.md)**

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Dieses Repository, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Das Ändern und Flashen der Firmware erfolgt ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust oder sonstige Schäden – für gar nichts.
