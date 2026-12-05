# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Vantrix Field Menu (How-To)

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Diese Anleitung, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Die Nutzung sowie das Ändern und Flashen der Firmware erfolgen ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust, rechtliche Konsequenzen oder sonstige Schäden – für gar nichts.

Diese Anleitung beschreibt den kompletten Ablauf (**Vantrix-HamPack950**, Repo: `VANTRIX-CODE/DN9ZH-RT950Pro`, Autor: **Vantrix (`DN9ZH`) Heiko Zschenderlein**), um einen eigenen **240 × 320 Pixel Vollbild-Startbildschirm** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** sowie das **8-Zeilen-„Vantrix“-Feld- & Notfunk-Menü** in die **Ferrite Firmware** für das **Radtel RT-950 Pro** einzubauen – inklusive automatischer Einrichtung eines frischen Rechners (Linux oder Windows), vollständigem SPI-Flash-Backup, Extended-Kanal-/Zonen-Klon, Bildkonvertierung, Firmware-Kompilierung und Flash-Vorgang.

---

## Warum 16-Bit RGB565 im MCU-Flash statt `logo.bin`?

| Eigenschaft | Standard `logo.bin` (SPI-Partition) | Diese Lösung (`logo_rgb565.bin` im MCU-Flash) |
| :--- | :--- | :--- |
| **Speicherort** | SPI-Flash-Partition (`0x240000`) | Eingebettet im MCU-Haupt-Flash (`APP_MAX = 1012 KB`) |
| **Speicherlimit** | **32 KB** (hartes Limit) | Bis zu **96 KB** RLE-komprimiert |
| **Farbtiefe** | Stark reduziert (oft nur 16–32 Farben) | **Echte 16-Bit RGB565 (65.536 Farben)** |
| **Bildschärfe** | Weichzeichner nötig, kleine Schrift verschwimmt | **Pixelgenau / verlustfrei**, gestochen scharfe Schrift |
| **Vorschau** | Keine | Automatische 240×320-PNG-Vorschau (`bootscreen_preview.png`) |

---

## Zusatz-Feature: Das 8-Zeilen-„Vantrix“-Feld- & Notfunk-Menü

Beide Setup-Skripte integrieren automatisch das kontraststarke **8-Zeilen-Vantrix-Menü** (`Vantrix   DN9ZH` im Header, Auswahlbalken in **AMBER**) direkt in den Hauptbildschirm (`crates/ferrite-app/src/screens/qmenu.rs` und `home.rs`):

- **Öffnen & Bedienen:** Auf dem Hauptbildschirm die Taste **`0` ca. 1 Sekunde gedrückt halten**. Navigation erfolgt per **`▲` / `▼`** oder **Drehknopf**, Umschalten per **`MENU`**, **`◀`** oder **`▶`**. Alle dauerhaften Schalter werden im internen Flash (`settings.rs` & `persist.rs`) gespeichert.
- **Menüpunkte im Detail:**
  1. **Bootscreen (`RGB565` ↔ `Owner`):** Schaltet `app.set.boot_card` dauerhaft im Flash um (1:1 synchron mit `MENU 0 7 3 3`).
  2. **Locator HUD (`OFF` ↔ `ON`):** Zeigt bei aktivem GPS-Fix den Maidenhead-Locator (`JO31`) oben rechts im Slot-Badge an.
  3. **Relay Info (`OFF` ↔ `ON`):** Zeigt die Relais-Ablage (`-7.6M`, `-600k`, `SMP`, `SPL`) und den TX-Subton (`T...`) im Slot-Badge an.
  4. **S-Meter dBm (`OFF` ↔ `ON`):** Blendet bei offenem Squelch oben links auf der aktiven Slot-Karte den kombinierten Rapport (`S9+...` / `S... dBm`) ein.
  5. **Field Watch (`OFF` → `15m` → `30m` → `60m`):** Überwacht Tasten-, Drehknopf- und PTT-Aktivität; zeigt nach Ablauf `Vantrix Watch: Check-In Due!`.
  6. **EMCOM 1-Tap (`OFF` ↔ `ACTIVE`):** Notfunk-Sofortprofil – schaltet auf dem aktiven Slot auf hohe Sendeleistung (`HIGH`), aktiviert `Field Watch` (`15m`) und zeigt `EMCOM 1-Tap: HIGH PWR + Watch`.
  7. **Reverse (`OFF` ↔ `ON`):** Tauscht RX- und TX-Frequenz des aktiven Slots direkt um (z. B. zum Prüfen der Relais-Eingabe).
  8. **Battery (`x.xxV` Live):** Zeigt die aktuelle Akkuspannung in Volt in Echtzeit und warnt unterhalb von `6.80V` (`Batt Low: < 6.80V Field Alert`).
- **Überlappungsfreie HUD-Aufteilung:** `S-Meter dBm` wird oben links auf der aktiven Karte gezeichnet, während `Relay Info` und `Locator HUD` nebeneinander im rechten Slot-Badge kombiniert werden.
- **Keine Tastenkonflikte:** Die Tastensperre (`#` lang), das Ferrite-Quick-Menü (`*` lang) und alle PTT-Tasten bleiben unverändert.

---

## Zusatz-Feature: Extended Kanal- & Zonen-Export / Klon (`tools/vantrix_clone.py`)

Beide Skripte erzeugen und nutzen das Hilfsskript `tools/vantrix_clone.py` über `ferrite_link`:

- **Export:** Liest alle Zonen (`zone ...`), Kanäle (`ch ...`) sowie zusätzliche Link-Sektionen (`info`, `set`, `pos`, `wp`, `quick`) aus dem Funkgerät aus und speichert sie gleichzeitig als strukturiertes **`.vxclone.json`** (inkl. Zeitstempel, Firmware-Build und Zählern) und als direkt lesbares **`.dump`**.
- **Klon / Import:** Überträgt gespeicherte `.vxclone.json`- oder `.dump`-Dateien Zeile für Zeile auf dasselbe oder ein zweites RT-950 Pro. Bereits vorhandene Kanäle/Zonen, die nicht im Bundle stehen, bleiben erhalten. Mit `--dry-run` / `-DryRun` lässt sich vorab ein Trockenlauf durchführen.

---

## Voraussetzungen

### Hardware
- **Funkgerät:** Radtel RT-950 Pro (voll geladen oder am Netzteil)
- **Programmierkabel:** USB-Programmierkabel (CH340, CP2102 oder FTDI)
- **PC:** Ubuntu/Debian Linux oder Windows 10/11 mit Internetzugang (für den einmaligen Download der Build-Tools und des Git-Repositories)

### Bildvorlage
- **Format:** `.png`, `.jpg`, `.jpeg` oder `.bmp`
- **Auflösung:** Optimal sind **240 × 320 Pixel** (Hochformat, Seitenverhältnis 3:4). Andere Auflösungen werden automatisch per Lanczos-Filter skaliert.
- **Skalierungsmodi:**
  - `fill` *(Standard)*: Füllt das 240×320-Display komplett aus (überstehende Ränder werden mittig beschnitten).
  - `fit`: Zeigt das gesamte Motiv unbeschnitten und füllt eventuelle Ränder tiefschwarz (`#000000`) auf.

---

## Schnellstart (Vollautomatische Skripte)

Beide Skripte sind so ausgelegt, dass sie auch auf einem **komplett frischen Rechner** alle benötigten Abhängigkeiten selbstständig installieren und danach durch alle 9 Schritte führen.

### Option A: Linux (Ubuntu / Debian)
```bash
chmod +x ~/rt950_complete_setup_backup_flash.sh
~/rt950_complete_setup_backup_flash.sh
```

**Weitere CLI-Parameter unter Linux:**
```bash
# Direkt mit Bild und Skalierungsmodus starten
./rt950_complete_setup_backup_flash.sh ~/Bilder/boot.png fill

# Nur kompilieren + Release-Archiv erzeugen (ohne Flashen)
./rt950_complete_setup_backup_flash.sh --build-only --release-zip

# Bereits kompilierte target/ferrite-tx.ffw direkt flashen
./rt950_complete_setup_backup_flash.sh --flash-only

# Kanäle & Zonen im Extended-Format exportieren / klonen
./rt950_complete_setup_backup_flash.sh --export-channels ~/backups/rt950_channels.vxclone.json
./rt950_complete_setup_backup_flash.sh --import-channels ~/backups/rt950_channels.vxclone.json --dry-run
./rt950_complete_setup_backup_flash.sh --import-channels ~/backups/rt950_channels.vxclone.json

# Verifiziertes SPI-Flash-Backup wiederherstellen
./rt950_complete_setup_backup_flash.sh --restore-backup
```

### Option B: Windows 10 / 11 (PowerShell)
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force
.\rt950_complete_setup_backup_flash.ps1
```

**Weitere CLI-Parameter unter Windows:**
```powershell
# Direkt mit Bild und Skalierungsmodus starten
.\rt950_complete_setup_backup_flash.ps1 -ImagePath "C:\Bilder\boot.png" -Mode fill

# Nur kompilieren + Release-ZIP erzeugen (ohne Flashen)
.\rt950_complete_setup_backup_flash.ps1 -BuildOnly -ReleaseZip

# Bereits kompilierte target/ferrite-tx.ffw direkt flashen
.\rt950_complete_setup_backup_flash.ps1 -FlashOnly

# Kanäle & Zonen im Extended-Format exportieren / klonen
.\rt950_complete_setup_backup_flash.ps1 -ExportChannels "C:\Backups\rt950_channels.vxclone.json"
.\rt950_complete_setup_backup_flash.ps1 -ImportChannels "C:\Backups\rt950_channels.vxclone.json" -DryRun
.\rt950_complete_setup_backup_flash.ps1 -ImportChannels "C:\Backups\rt950_channels.vxclone.json"

# Verifiziertes SPI-Flash-Backup wiederherstellen
.\rt950_complete_setup_backup_flash.ps1 -RestoreBackup
```

---

## Erzeugte Backups & Artefakte

Alle Sicherungen landen standardmäßig unter `~/ferrite-backups` (bzw. `%USERPROFILE%\ferrite-backups`):

- `radio_spi_backup.bin`: Verifiziertes Voll-Backup des SPI-Flash-Chips (inkl. Prüfung des Kalibrierungssektors `0xF000`).
- `marker.bin`: 16-Byte-MCU-Marker-Sektor (`0x080F0000`).
- `vantrix_profile.json`: Speichert zuletzt verwendetes Bootscreen-Bild, Skalierungsmodus und seriellen Port.
- `session_<YYYYMMDD_HHMMSS>/`: Archiviert Originaldateien (`.orig`), `logo_rgb565.bin`, `bootscreen_preview.png` und die kompilierte `ferrite-tx-<Zeitstempel>.ffw`.