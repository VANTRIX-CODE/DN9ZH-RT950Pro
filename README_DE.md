# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen (How-To)

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Diese Anleitung, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Die Nutzung sowie das Ändern und Flashen der Firmware erfolgen ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust, rechtliche Konsequenzen oder sonstige Schäden – für gar nichts.

Diese Anleitung beschreibt den kompletten Ablauf, um einen eigenen **240 × 320 Pixel Vollbild-Startbildschirm** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** in die **Ferrite Firmware** für das **Radtel RT-950 Pro** einzubauen – inklusive automatischer Einrichtung eines frischen Rechners (Linux oder Windows), vollständigem SPI-Flash-Backup, Bildkonvertierung, Firmware-Kompilierung und Flash-Vorgang.

---

## Warum 16-Bit RGB565 im MCU-Flash statt `logo.bin`?

| Eigenschaft | Standard `logo.bin` (SPI-Partition) | Diese Lösung (`logo_rgb565.bin` im MCU-Flash) |
| :--- | :--- | :--- |
| **Speicherort** | SPI-Flash-Partition (`0x240000`) | Eingebettet im MCU-Haupt-Flash (`APP_MAX = 1012 KB`) |
| **Speicherlimit** | **32 KB** (hartes Limit) | Bis zu **96 KB** RLE-komprimiert |
| **Farbtiefe** | Stark reduziert (oft nur 16–32 Farben) | **Echte 16-Bit RGB565 (65.536 Farben)** |
| **Bildschärfe** | Weichzeichner nötig, kleine Schrift verschwimmt | **Pixelgenau / verlustfrei**, gestochen scharfe Schrift |

---

## Voraussetzungen

### Hardware
* **Funkgerät:** Radtel RT-950 Pro (voll geladen oder am Netzteil)
* **Programmierkabel:** USB-Programmierkabel (CH340, CP2102 oder FTDI)
* **PC:** Ubuntu/Debian Linux oder Windows 10/11 mit Internetzugang (für den einmaligen Download der Build-Tools und des Git-Repositories)

### Bildvorlage
* **Format:** `.png`, `.jpg`, `.jpeg` oder `.bmp`
* **Auflösung:** Optimal sind **240 × 320 Pixel** (Hochformat, Seitenverhältnis 3:4). Andere Auflösungen werden automatisch per Lanczos-Filter skaliert.
* **Skalierungsmodi:**
  * `fill` *(Standard)*: Füllt das 240×320-Display komplett aus (überstehende Ränder werden mittig beschnitten).
  * `fit`: Zeigt das gesamte Motiv unbeschnitten und füllt eventuelle Ränder tiefschwarz (`#000000`) auf.

---

## Schnellstart (Vollautomatische Skripte)

Beide Skripte sind so ausgelegt, dass sie auch auf einem **komplett frischen Rechner** alle benötigten Abhängigkeiten selbstständig installieren und danach durch alle 9 Schritte führen.

### Option A: Linux (Ubuntu / Debian)
```bash
chmod +x ~/rt950_complete_setup_backup_flash.sh
~/rt950_complete_setup_backup_flash.sh
```
*(Optional mit direkten Parametern: `~/rt950_complete_setup_backup_flash.sh ~/Downloads/mein_logo.jpg fill`)*

### Option B: Windows 10 / 11 (PowerShell)
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
& "$env:USERPROFILE\Downloads\rt950_complete_setup_backup_flash-v4.ps1"
```
*(Optional mit festem COM-Port: `& "$env:USERPROFILE\Downloads\rt950_complete_setup_backup_flash-v4.ps1" -Port COM3`)*

---

## Alle 9 Schritte im Detail

### Schritt 1: Manuelle Eingaben & Parameter festlegen
Beim Start fragt das Skript interaktiv folgende Werte ab (sofern sie nicht beim Aufruf übergeben wurden):
1. **Pfad zur Bilddatei:** Beliebiges Bild (`.png`, `.jpg`, `.jpeg`, `.bmp`). Anführungszeichen aus Drag-and-Drop werden automatisch bereinigt.
2. **Skalierungsmodus:** `fill` (Vollbild-Zuschnitt) oder `fit` (komplettes Bild mit schwarzen Balken).
3. **Git-Repository-URL:** URL des Ferrite-Firmware-Repositories (wird bei bereits vorhandenem Klon automatisch aus `origin` übernommen).

---

### Schritt 2: System-Werkzeuge & USB-Berechtigungen einrichten
* **Unter Linux (`apt-get`):**
  * Installiert `git`, `curl`, `build-essential`, `pkg-config`, `libudev-dev`, `binutils-arm-none-eabi`, `usbutils`, `python3`, `python3-venv` und `python3-pip`.
  * Fügt den aktuellen Benutzer der Gruppe `dialout` hinzu, damit serieller Zugriff auf `/dev/ttyUSB*` bzw. `/dev/ttyACM*` möglich ist.
* **Unter Windows (`winget`):**
  * Prüft und installiert bei Bedarf **Git for Windows** (inklusive *Git Bash* für `tools/mkbtf.sh`), **Python 3.12** und die **ARM GNU Embedded Toolchain**.
  * Filtert die Microsoft-Store-App-Aliase (`WindowsApps`) heraus, damit keine Platzhalter-Fehler (Exit-Code 49) auftreten.

---

### Schritt 3: Rust-Compiler & Embedded-ARM-Target installieren
1. Prüft, ob `rustup` vorhanden ist, und installiert andernfalls die aktuelle stabile Rust-Toolchain:
   * **Linux:** Standard-Host-Toolchain via `sh.rustup.rs`.
   * **Windows:** Eigenständiger `x86_64-pc-windows-gnu`-Host (erspart die Installation der mehrere Gigabyte großen Visual Studio C++ Build Tools).
2. Installiert das Cross-Compile-Target für den Mikrocontroller des RT-950 Pro sowie die Binary-Werkzeuge:
   ```bash
   rustup target add thumbv7em-none-eabihf
   rustup component add llvm-tools-preview
   ```

---

### Schritt 4: Ferrite-Firmware-Repository klonen / aktualisieren
* Ist noch kein Repository vorhanden, wird es nach `~/ferrite-build` (Linux) bzw. `%USERPROFILE%\ferrite-build` (Windows) geklont.
* Existiert bereits ein Klon, wird er per `git fetch`, `git reset --hard` und `git clean -fd` auf einen sauberen Ausgangszustand gebracht, damit keine alten Patches kollidieren.

---

### Schritt 5: Isolierte Python-Umgebung (`.venv`) einrichten
1. Erstellt im Arbeitsverzeichnis eine virtuelle Python-Umgebung (`.venv`).
2. Installiert die benötigten Python-Bibliotheken:
   * `Pillow` (Bildskalierung und Pixel-Auslesung)
   * `pyserial` (serielles Backup- und Flash-Protokoll)
3. **Nur Windows:** Kopiert `python.exe` als `python3.exe` und erzeugt ein Python-Hilfsskript `shasum` in `.venv\Scripts`, damit das Build-Skript `tools/mkbtf.sh` in *Git Bash* ohne fehlende Unix-Tools durchläuft.

---

### Schritt 6: Vollständiges SPI-Flash-Backup & MCU-Marker auslesen
Vor jeder Änderung an der Firmware wird ein verifiziertes Voll-Backup des Funkgeräts erstellt und unter `~/ferrite-backups/` (bzw. `%USERPROFILE%\ferrite-backups\`) abgelegt:

1. **Prüfung auf vorhandenes Backup:** Sucht nach einer gültigen 2-, 4- oder 8-MB-Datei (`radio_spi_backup.bin`) und prüft:
   * Ist der **Kalibrierungssektor (`0xF000`, 4 KB)** intakt (weder leer `0xFF` noch genullt `0x00`)?
   * Liegt bei `0x300000` kein unvollständiges Stock-Update (`0x5AA5` / `0xA55A`) vor?
2. **Falls noch kein Backup existiert (Erstinstallation):**
   * Baut die minimale Reader-Firmware (`tools/mkbtf.sh reader` → `target/ferrite-reader.btf`).
   * Flasht den `Backup Reader` auf das eingeschaltete RT-950 Pro.
   * Liest über das serielle Reader-Protokoll (`115200` Baud Konsole) zunächst den **16-Byte Stock-Marker-Sektor** bei `0x080F0000` aus (`mdump 0x080F0000 16` → `marker.bin`).
   * Schaltet für den eigentlichen Speicherdump auf **`500000` Baud** hoch (mit automatischem Fallback auf `115200` Baud), führt den `FDS1` / `FDOK`-Handshake durch und überträgt den kompletten SPI-Flash blockweise mit CRC32-Prüfung pro Block sowie Gesamt-CRC32-Abgleich am Ende (`radio_spi_backup.bin`).

---

### Schritt 7: Startbild verlustfrei in 16-Bit RGB565 konvertieren
Das Hilfsskript `tools/mk_bootscreen.py` wandelt das Eingabebild in die Datei `crates/ferrite-ui/src/logo_rgb565.bin` um:
1. Skaliert das Bild mit Lanczos-Resampling auf exakt **240 × 320 Pixel** (`fill` oder `fit`).
2. Wandelt jedes Pixel in das native **16-Bit RGB565-Format** (`5 Bit Rot`, `6 Bit Grün`, `5 Bit Blau`) um; sehr dunkle Pixel (`R, G, B < 10`) werden sauber auf `0x0000` gesetzt.
3. Komprimiert den Pixelstrom verlustfrei mit **16-Bit PackBits-RLE** und schreibt den Header (`RGB5` + 32-Bit Stream-Länge).
4. Prüft, ob die Datei unter dem MCU-Flash-Budget von **96.000 Bytes** liegt (falls ein extrem verrauschtes Foto größer ausfällt, wechselt das Skript automatisch ohne Weichzeichner auf RGB555 oder RGB444).

---

### Schritt 8: Firmware-UI patchen & kompilieren (`ferrite-tx.ffw`)
1. **`crates/ferrite-ui/src/logo.rs` ersetzen:** Bettet `logo_rgb565.bin` per `include_bytes!` direkt in die Firmware ein und ergänzt den Vollbild-Decoder `draw_fullscreen()`, der den RLE-Strom zeilenweise (`240` Pixel Puffer) direkt an das Display sendet.
2. **`crates/ferrite-ui/src/boot.rs` patchen:** Leitet den Startbildschirm auf `draw_fullscreen()` um, sobald ein gültiges `RGB5`-Vollbild vorhanden ist, und deaktiviert die Standard-Startanimation.
3. **Kompilieren & Paketieren:**
   ```bash
   bash tools/mkbtf.sh tx
   ```
   Prüft RAM- und Stack-Verbrauch (`slowcheck: ok`, `stackcheck: ok`) und erzeugt das signierbare/lokale Firmware-Paket `target/ferrite-tx.ffw`.

---

### Schritt 9: Eigene Firmware mit verifiziertem Backup flashen
1. Schließt eventuell noch offene Instanzen von *Ferrite Console*, damit der serielle Port frei ist.
2. Befindet sich das Funkgerät noch im `Backup Reader`-Modus aus Schritt 6, sendet das Skript automatisch den Befehl `reboot`, um direkt in den Bootloader zu wechseln.
3. Überträgt die kompilierte Firmware zusammen mit dem verifizierten SPI-Backup auf das Funkgerät:
   ```bash
   python tools/flash.py <PORT> target/ferrite-tx.ffw --backup radio_spi_backup.bin --dev-unsigned --progress
   ```
4. Nach Abschluss (`100%`) startet das RT-950 Pro automatisch neu und zeigt den neuen **16-Bit-RGB565-Bootscreen**.

---

## Backup-Ablage & Wiederverwendung

Alle wichtigen Dateien werden dauerhaft unter `~/ferrite-backups/` (Linux) bzw. `%USERPROFILE%\ferrite-backups\` (Windows) gesichert:

```text
ferrite-backups/
├── radio_spi_backup.bin        # Permanentes Voll-Backup des SPI-Flashs (inkl. Kalibrierung 0xF000)
├── marker.bin                  # 16-Byte MCU-Marker-Sektor (0x080F0000) für Rückkehr zur Stock-FW
└── session_YYYYMMDD_HHMMSS/    # Archiv pro Durchlauf
    ├── logo.rs.orig            # Original-Quellcode
    ├── boot.rs.orig            # Original-Quellcode
    ├── logo_rgb565.bin         # Generierter RGB565-Bootscreen
    └── ferrite-tx-*.ffw        # Fertig gebaute Firmware-Datei
```

### Später ein anderes Startbild einspielen
Einfach dasselbe Skript erneut mit dem neuen Bild aufrufen. Da `radio_spi_backup.bin` bereits verifiziert auf der Festplatte liegt, wird **Schritt 6 automatisch übersprungen** und nur das neue Bild konvertiert, kompiliert und geflasht.

---

## Troubleshooting

* **Port ist belegt / „Access is denied“:** *Ferrite Console* oder ein anderes Terminalprogramm schließen, bevor das Skript gestartet wird.
* **Ubuntu meldet `[[: not found`:** Das Skript wurde versehentlich mit `sh` statt `bash` gestartet. Mit `bash ~/rt950_complete_setup_backup_flash.sh` ausführen.
* **Bootloader antwortet nicht beim Flashen:** Während `waiting up to 30 s for the bootloader...` angezeigt wird, das Funkgerät einmal am Drehschalter aus- und wieder einschalten.
