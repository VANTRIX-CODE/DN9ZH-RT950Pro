# Radtel RT-950 Pro – Custom Lossless RGB565 Bootscreen & Locator HUD (How-To)

> **Haftungsausschluss / Disclaimer („As Is“):**  
> Diese Anleitung, alle Skripte und der bereitgestellte Code werden **ohne jegliche Garantie („as is“)** zur Verfügung gestellt. Die Nutzung sowie das Ändern und Flashen der Firmware erfolgen ausschließlich auf eigene Gefahr. Ich übernehme **keinerlei Verantwortung oder Haftung** für Schäden am Funkgerät (z. B. Brick, Verlust von Kalibrierungsdaten), Datenverlust, rechtliche Konsequenzen oder sonstige Schäden – für gar nichts.

Diese Anleitung beschreibt den kompletten Ablauf, um einen eigenen **240 × 320 Pixel Vollbild-Startbildschirm** in verlustfreier **16-Bit RGB565-Farbtiefe (65.536 Farben)** sowie ein **umschaltbares Maidenhead-Locator- & Peilungs-HUD** in die **Ferrite Firmware** für das **Radtel RT-950 Pro** einzubauen – inklusive automatischer Einrichtung eines frischen Rechners (Linux oder Windows), vollständigem SPI-Flash-Backup, Bildkonvertierung, Firmware-Kompilierung und Flash-Vorgang.

---

## Warum 16-Bit RGB565 im MCU-Flash statt `logo.bin`?

| Eigenschaft | Standard `logo.bin` (SPI-Partition) | Diese Lösung (`logo_rgb565.bin` im MCU-Flash) |
| :--- | :--- | :--- |
| **Speicherort** | SPI-Flash-Partition (`0x240000`) | Eingebettet im MCU-Haupt-Flash (`APP_MAX = 1012 KB`) |
| **Speicherlimit** | **32 KB** (hartes Limit) | Bis zu **96 KB** RLE-komprimiert |
| **Farbtiefe** | Stark reduziert (oft nur 16–32 Farben) | **Echte 16-Bit RGB565 (65.536 Farben)** |
| **Bildschärfe** | Weichzeichner nötig, kleine Schrift verschwimmt | **Pixelgenau / verlustfrei**, gestochen scharfe Schrift |

---

## Zusatz-Feature: Umschaltbares Maidenhead-Locator- & Peilungs-HUD

Beide Setup-Skripte integrieren automatisch eine umschaltbare **Locator- & Peilungs-Anzeige** direkt in den Hauptbildschirm (`crates/ferrite-app/src/screens/home.rs`):

- **Ein- und Ausschalten:** Auf dem Hauptbildschirm die Taste **`0` ca. 1 Sekunde gedrückt halten**. Eine Einblendung bestätigt **`Locator & Bearing: ON`** bzw. **`OFF`**.
- **Anzeige im Betrieb:** Zeigt bei aktivem GPS oder hinterlegter *Fixed position* oben rechts auf der aktiven Slot-Karte deinen aktuellen **6-stelligen Maidenhead-Locator** (z. B. `JO31aa`) sowie die **Kompassrichtung** (`N`, `NE`, `E`, `SE`, `S`, `SW`, `W`, `NW`) zum gespeicherten Kanalziel oder deiner hinterlegten Heimat-/Zielkoordinate an – auch im VFO-Modus.
- **Keine Tastenkonflikte:** Beim Einschalten des Geräts standardmäßig deaktiviert; die Tastensperre (`#` lang), das Quick-Menü (`*` lang) und die PTT-Tasten bleiben unverändert.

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
