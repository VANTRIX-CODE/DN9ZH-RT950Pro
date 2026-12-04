#!/usr/bin/env bash
[ -z "${BASH_VERSION:-}" ] && exec bash "$0" "$@"
set -euo pipefail

# ==============================================================================
# Vantrix-HamPack950 (Radtel RT-950 Pro) - Bootscreen, Vantrix Menu & Flasher
# Author : Vantrix (DN9ZH) Heiko Zschenderlein
# Repo   : https://github.com/VANTRIX-CODE/DN9ZH-RT950Pro
# ==============================================================================

REPO_URL="${REPO_URL:-}"
FW_REVISION="${FW_REVISION:-}"
FW_ACTION="${FW_ACTION:-}"
WORK_DIR="${WORK_DIR:-$HOME/ferrite-build}"
BACKUP_ROOT="${BACKUP_ROOT:-$HOME/ferrite-backups}"
PORT="${PORT:-auto}"

TOTAL_STEPS=9
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
SESSION_BACKUP_DIR="$BACKUP_ROOT/session_$TIMESTAMP"
CANONICAL_SPI_BACKUP="$BACKUP_ROOT/radio_spi_backup.bin"
CANONICAL_MARKER_BACKUP="$BACKUP_ROOT/marker.bin"

# --- Progress & Logging Helpers ---
step() {
    local num="$1"
    local title="$2"
    local pct=$(( num * 100 / TOTAL_STEPS ))
    printf "\n==============================================================================\n"
    printf "[Step %d/%d | %3d%%] %s\n" "$num" "$TOTAL_STEPS" "$pct" "$title"
    printf "==============================================================================\n"
}

info() {
    printf "  -> %s\n" "$*"
}

warn() {
    printf "  [WARN] %s\n" "$*" >&2
}

die() {
    printf "\n  [ERROR] %s\n" "$*" >&2
    exit 1
}

# Validate that a file is a genuine 2/4/8 MB RT-950 Pro SPI backup with valid calibration at 0xF000
validate_spi_backup() {
    local candidate="$1"
    python3 - "$candidate" << 'PY'
import os, sys
p = sys.argv[1]
if not os.path.isfile(p):
    sys.exit(1)
sz = os.path.getsize(p)
if sz not in (2097152, 4194304, 8388608):
    sys.exit(1)
with open(p, "rb") as f:
    f.seek(0xF000)
    cal = f.read(4096)
    if len(cal) != 4096 or cal.count(0xFF) == 4096 or cal.count(0x00) == 4096:
        sys.exit(1)
    if sz >= 0x300002:
        f.seek(0x300000)
        if f.read(2) in (b"\x5A\xA5", b"\xA5\x5A"):
            sys.exit(1)
sys.exit(0)
PY
}

printf "==============================================================================\n"
printf "  Vantrix-HamPack950 (RT-950 Pro) - Setup, Backup, Vantrix Menu & Flasher\n"
printf "  Author: Vantrix (DN9ZH) Heiko Zschenderlein\n"
printf "==============================================================================\n"

# ==============================================================================
step 1 "Manual Input: Bootscreen Image, Scaling Mode & Firmware Source"
# ==============================================================================
IMAGE_INPUT="${1:-}"
if [[ -z "$IMAGE_INPUT" ]]; then
    read -e -rp "  Enter path to bootscreen image (PNG/JPG/JPEG/BMP): " IMAGE_INPUT
fi

# Strip quotes (e.g. from drag-and-drop) and expand leading '~'
IMAGE_INPUT="${IMAGE_INPUT%\"}"
IMAGE_INPUT="${IMAGE_INPUT#\"}"
IMAGE_INPUT="${IMAGE_INPUT%\'}"
IMAGE_INPUT="${IMAGE_INPUT#\'}"
IMAGE_INPUT="${IMAGE_INPUT/#\~/$HOME}"

[[ -n "$IMAGE_INPUT" ]] || die "No image path provided."
[[ -f "$IMAGE_INPUT" ]] || die "Image file not found: $IMAGE_INPUT"
IMAGE_ABS="$(realpath "$IMAGE_INPUT")"

MODE_INPUT="${2:-}"
if [[ -z "$MODE_INPUT" ]]; then
    read -rp "  Choose scaling mode [fill = crop to 240x320, fit = black bars] (default: fill): " MODE_INPUT
    MODE_INPUT="${MODE_INPUT:-fill}"
fi
[[ "$MODE_INPUT" == "fill" || "$MODE_INPUT" == "fit" ]] || die "Invalid mode '$MODE_INPUT'. Use 'fill' or 'fit'."

UPDATE_FIRMWARE_REPO=true

if [[ -d "$WORK_DIR/.git" ]]; then
    EXISTING_URL="$(git -C "$WORK_DIR" remote get-url origin 2>/dev/null || true)"
    EXISTING_REV="$(git -C "$WORK_DIR" describe --tags --always 2>/dev/null || git -C "$WORK_DIR" rev-parse --short HEAD 2>/dev/null || echo "unknown")"

    if [[ -n "$FW_ACTION" ]]; then
        FW_CHOICE="${FW_ACTION,,}"
    else
        printf "\n  Existing Ferrite firmware repository found in: %s\n" "$WORK_DIR"
        printf "    URL      : %s\n" "$EXISTING_URL"
        printf "    Revision : %s\n" "$EXISTING_REV"
        printf "    [1] Use existing local firmware (keep current revision, no download)\n"
        printf "    [2] Download / switch to another firmware revision or URL (keeps SPI backup & venv)\n"
        read -rp "  Choose option [1 or 2] (default: 1): " PROMPT_CHOICE
        if [[ "$PROMPT_CHOICE" == "2" ]]; then
            FW_CHOICE="update"
        else
            FW_CHOICE="keep"
        fi
    fi

    if [[ "$FW_CHOICE" == "1" || "$FW_CHOICE" == "keep" || "$FW_CHOICE" == "existing" ]]; then
        UPDATE_FIRMWARE_REPO=false
        REPO_URL="$EXISTING_URL"
    else
        UPDATE_FIRMWARE_REPO=true
        DEFAULT_URL="${REPO_URL:-$EXISTING_URL}"
        read -rp "  Enter Ferrite Git repository URL (Enter to keep: $DEFAULT_URL): " INPUT_URL
        REPO_URL="${INPUT_URL:-$DEFAULT_URL}"
        if [[ -z "$FW_REVISION" ]]; then
            read -rp "  Enter target firmware revision / tag / branch / commit (Enter for latest default branch): " FW_REVISION
        fi
    fi
else
    UPDATE_FIRMWARE_REPO=true
    if [[ -z "$REPO_URL" ]]; then
        read -rp "  Enter Ferrite firmware Git repository URL: " REPO_URL
    fi
    if [[ -z "$FW_REVISION" ]]; then
        read -rp "  Enter target firmware revision / tag / branch / commit (Enter for default branch): " FW_REVISION
    fi
fi

[[ -n "$REPO_URL" ]] || die "Git repository URL is required."

info "Bootscreen image : $IMAGE_ABS"
info "Scaling mode     : $MODE_INPUT (240x320)"
if [[ "$UPDATE_FIRMWARE_REPO" == true ]]; then
    info "Firmware action  : Download / update firmware source"
else
    info "Firmware action  : Use existing local firmware source"
fi
info "Git repository   : $REPO_URL"
[[ -n "$FW_REVISION" ]] && info "Target revision  : $FW_REVISION"
info "Build directory  : $WORK_DIR"
info "Backup directory : $BACKUP_ROOT"

# ==============================================================================
step 2 "Installing System Dependencies & Configuring Serial Permissions"
# ==============================================================================
if command -v apt-get >/dev/null 2>&1; then
    info "Updating APT package index and installing required build/USB tools..."
    sudo apt-get update -qq
    sudo apt-get install -y \
        git curl ca-certificates build-essential pkg-config \
        libudev-dev binutils-arm-none-eabi usbutils \
        python3 python3-venv python3-pip
else
    warn "apt-get not found. Ensure git, curl, build-essential, binutils-arm-none-eabi, and python3 are installed."
fi

if getent group dialout >/dev/null 2>&1; then
    if ! id -nG "$USER" | grep -qw "dialout"; then
        info "Adding user '$USER' to 'dialout' group for serial port access..."
        sudo usermod -aG dialout "$USER"
    else
        info "User '$USER' is already a member of 'dialout'."
    fi
fi

# ==============================================================================
step 3 "Installing Rust Toolchain & Embedded ARM Cortex-M4F Target"
# ==============================================================================
if [[ -f "$HOME/.cargo/env" ]]; then
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
fi

if ! command -v rustup >/dev/null 2>&1; then
    info "Rust toolchain not found. Installing rustup..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
else
    info "Rust toolchain found ($(rustc --version))."
fi

info "Ensuring embedded target 'thumbv7em-none-eabihf' and 'llvm-tools-preview' are installed..."
rustup target add thumbv7em-none-eabihf
rustup component add llvm-tools-preview || true
info "Rust embedded environment ready."

# ==============================================================================
step 4 "Preparing Ferrite Firmware Repository (Keep Existing or Fetch Revision)"
# ==============================================================================
if [[ "$UPDATE_FIRMWARE_REPO" == false && -d "$WORK_DIR/.git" ]]; then
    info "Keeping existing local repository in $WORK_DIR without downloading..."
    git -C "$WORK_DIR" checkout -- crates/
elif [[ -d "$WORK_DIR/.git" ]]; then
    info "Updating existing Git repository in $WORK_DIR (preserving .venv and backups)..."
    git -C "$WORK_DIR" remote set-url origin "$REPO_URL"
    git -C "$WORK_DIR" fetch --progress --tags --prune origin

    if [[ -n "$FW_REVISION" ]]; then
        info "Checking out requested revision '$FW_REVISION'..."
        if git -C "$WORK_DIR" rev-parse --verify "origin/$FW_REVISION" >/dev/null 2>&1; then
            git -C "$WORK_DIR" checkout -B "$FW_REVISION" "origin/$FW_REVISION"
        else
            git -C "$WORK_DIR" checkout --detach "$FW_REVISION"
        fi
    else
        REMOTE_HEAD="$(git -C "$WORK_DIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
        if [[ -n "$REMOTE_HEAD" ]]; then
            DEFAULT_BRANCH="${REMOTE_HEAD#origin/}"
        else
            DEFAULT_BRANCH="$(git -C "$WORK_DIR" symbolic-ref --short HEAD 2>/dev/null || echo "main")"
        fi
        git -C "$WORK_DIR" checkout -B "$DEFAULT_BRANCH" "origin/$DEFAULT_BRANCH"
    fi
    git -C "$WORK_DIR" reset --hard
else
    info "Cloning repository into $WORK_DIR..."
    git clone --progress "$REPO_URL" "$WORK_DIR"
    if [[ -n "$FW_REVISION" ]]; then
        info "Checking out requested revision '$FW_REVISION'..."
        git -C "$WORK_DIR" checkout "$FW_REVISION"
    fi
fi

TAG_DESC="$(git -C "$WORK_DIR" describe --tags --always 2>/dev/null || true)"
COMMIT_HASH="$(git -C "$WORK_DIR" rev-parse --short HEAD)"
info "Repository ready at $TAG_DESC ($COMMIT_HASH)."

# ==============================================================================
step 5 "Setting Up Isolated Python Virtual Environment (.venv)"
# ==============================================================================
cd "$WORK_DIR"
if [[ ! -x ".venv/bin/python" ]]; then
    info "Creating virtual environment in $WORK_DIR/.venv..."
    python3 -m venv .venv
fi

info "Installing Pillow and pyserial..."
.venv/bin/python -m pip install --upgrade --quiet pip
.venv/bin/python -m pip install --progress-bar on pillow pyserial
info "Python dependencies installed."

# ==============================================================================
step 6 "Reading & Verifying Full Radio SPI Flash Backup"
# ==============================================================================
mkdir -p "$BACKUP_ROOT" "$SESSION_BACKUP_DIR"

# Archive original source files
cp -v crates/ferrite-ui/src/logo.rs "$SESSION_BACKUP_DIR/logo.rs.orig"
cp -v crates/ferrite-ui/src/boot.rs "$SESSION_BACKUP_DIR/boot.rs.orig"
[[ -f crates/ferrite-app/src/screens/home.rs ]] && cp -v crates/ferrite-app/src/screens/home.rs "$SESSION_BACKUP_DIR/home.rs.orig"
[[ -f crates/ferrite-app/src/screens/qmenu.rs ]] && cp -v crates/ferrite-app/src/screens/qmenu.rs "$SESSION_BACKUP_DIR/qmenu.rs.orig"

# Helper to choose sudo automatically if current session does not yet have dialout active
set_serial_runner() {
    SERIAL_RUNNER=(.venv/bin/python)
    for dev in /dev/ttyUSB* /dev/ttyACM*; do
        if [[ -e "$dev" && ! -w "$dev" ]]; then
            SERIAL_RUNNER=(sudo .venv/bin/python)
            break
        fi
    done
}

# Create dedicated native Backup Reader dumper speaking the exact fdump/mdump protocol
cat << 'EOF' > tools/dump_radio_backup.py
#!/usr/bin/env python3
import glob, os, re, struct, sys, time, zlib
import serial

CONSOLE_BAUD = 115200
BLOCK_SIZE = 4096
HDR_LEN = 10
ACK = b"\x06"
NAK = b"\x15"

def resolve_port(port_arg):
    if port_arg and port_arg != "auto":
        return port_arg
    candidates = sorted(glob.glob("/dev/ttyUSB*") + glob.glob("/dev/ttyACM*"))
    if not candidates:
        raise RuntimeError("No USB serial cable detected (/dev/ttyUSB* or /dev/ttyACM*).")
    return candidates[0]

def wait_prompt(ser, timeout=2.5):
    ser.reset_input_buffer()
    ser.write(b"\r\n")
    ser.flush()
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while time.monotonic() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            buf.extend(chunk)
            if buf.endswith(b"> ") or b"\n> " in buf:
                return True
    return False

def send_cmd(ser, cmd, timeout=3.0):
    ser.reset_input_buffer()
    ser.write((cmd + "\r\n").encode("ascii"))
    ser.flush()
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while time.monotonic() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            buf.extend(chunk)
            if buf.endswith(b"> ") or b"\n> " in buf:
                break
    return buf.decode("latin1", errors="replace")

def read_exact(ser, n, timeout=2.0):
    deadline = time.monotonic() + timeout
    out = bytearray()
    while len(out) < n and time.monotonic() < deadline:
        chunk = ser.read(n - len(out))
        if chunk:
            out.extend(chunk)
    return bytes(out)

def dump_spi_once(ser, total_bytes, dump_baud):
    ser.baudrate = CONSOLE_BAUD
    ser.timeout = 0.05
    if not wait_prompt(ser, timeout=2.0):
        raise RuntimeError("Backup Reader prompt did not respond.")

    ser.reset_input_buffer()
    cmd = f"fdump 0 {total_bytes} {dump_baud}\r\n".encode("ascii")
    ser.write(cmd)
    ser.flush()

    # Wait for single-line 'ready' response before baud switch
    deadline = time.monotonic() + 3.0
    line = bytearray()
    while time.monotonic() < deadline:
        b = ser.read(1)
        if not b:
            continue
        line.extend(b)
        if b == b"\n":
            txt = line.decode("latin1", errors="replace").strip()
            if "ready" in txt:
                break
            if txt.startswith("fdump:") and "ready" not in txt:
                raise RuntimeError(f"Radio refused fdump: {txt}")
            line.clear()
    else:
        raise RuntimeError("Timed out waiting for fdump ready line.")

    # Switch to high-speed dump baudrate and perform FDS1 -> FDOK handshake
    ser.baudrate = dump_baud
    time.sleep(0.03)
    ser.reset_input_buffer()

    sync_deadline = time.monotonic() + 3.0
    rx = bytearray()
    synced = False
    while time.monotonic() < sync_deadline:
        ser.write(b"FDS1")
        ser.flush()
        time.sleep(0.04)
        if ser.in_waiting:
            rx.extend(ser.read(ser.in_waiting))
            if b"FDOK" in rx:
                synced = True
                break
    if not synced:
        ser.baudrate = CONSOLE_BAUD
        raise RuntimeError(f"Handshake failed (no FDOK at {dump_baud} baud).")

    # Wait for radio's post-FDOK pause (20 ms) before first frame arrives
    time.sleep(0.03)
    ser.reset_input_buffer()

    spi_buf = bytearray(total_bytes)
    done = 0
    last_pct = -1
    end_crc = None

    while True:
        # Locate 'FD' frame magic
        b0 = read_exact(ser, 1, timeout=2.5)
        if not b0:
            ser.write(NAK)
            ser.flush()
            continue
        if b0 != b"F":
            continue
        b1 = read_exact(ser, 1, timeout=1.0)
        if b1 != b"D":
            continue
        rest_hdr = read_exact(ser, HDR_LEN - 2, timeout=1.0)
        if len(rest_hdr) != HDR_LEN - 2:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        hdr = b"FD" + rest_hdr
        ftype = hdr[2]
        faddr, flen = struct.unpack("<IH", hdr[4:10])
        payload = read_exact(ser, flen, timeout=2.0)
        fcrc_raw = read_exact(ser, 4, timeout=1.0)

        if len(payload) != flen or len(fcrc_raw) != 4:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        expected_crc = struct.unpack("<I", fcrc_raw)[0]
        actual_crc = zlib.crc32(hdr + payload) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            ser.reset_input_buffer()
            ser.write(NAK)
            ser.flush()
            continue

        ser.write(ACK)
        ser.flush()

        if ftype == ord("B"):
            spi_buf[faddr:faddr + flen] = payload
            done = max(done, faddr + flen)
            pct = (done * 100) // total_bytes
            if pct != last_pct:
                last_pct = pct
                print(f"\r  -> SPI flash backup progress: {pct:3d}% ({done // 1024} / {total_bytes // 1024} KB)", end="", flush=True)
        elif ftype == ord("E"):
            _st, _ln, end_crc, resends = struct.unpack("<IIII", payload[:16])
            print(f"\r  -> SPI flash backup progress: 100% ({total_bytes // 1024} / {total_bytes // 1024} KB, resends={resends})   ")
            break

    # Switch back to console baudrate and wait for radio's RESULT_PAUSE_MS (500 ms)
    time.sleep(0.1)
    ser.baudrate = CONSOLE_BAUD
    time.sleep(0.55)
    ser.reset_input_buffer()

    calc_total_crc = zlib.crc32(spi_buf) & 0xFFFFFFFF
    if end_crc is not None and calc_total_crc != end_crc:
        raise RuntimeError(f"Whole-chip CRC32 mismatch: got {calc_total_crc:08X}, radio reported {end_crc:08X}")

    return bytes(spi_buf)

def main():
    if len(sys.argv) < 3:
        print("Usage: dump_radio_backup.py <port|auto> <out_spi.bin> [out_marker.bin]", file=sys.stderr)
        sys.exit(1)

    mode_or_port = sys.argv[1]
    out_spi = sys.argv[2]
    out_marker = sys.argv[3] if len(sys.argv) > 3 else None

    port = resolve_port(mode_or_port)
    ser = serial.Serial(port, CONSOLE_BAUD, timeout=0.1)
    try:
        if "--probe-only" in sys.argv:
            sys.exit(0 if wait_prompt(ser, timeout=1.2) else 1)

        if "--reboot-only" in sys.argv:
            if wait_prompt(ser, timeout=1.2):
                ser.write(b"reboot\r\n")
                ser.flush()
                time.sleep(0.05)
            sys.exit(0)

        if not wait_prompt(ser, timeout=3.0):
            raise RuntimeError(f"Backup Reader is not active on {port}.")

        flash_out = send_cmd(ser, "flash", timeout=3.0)
        m = re.search(r"flash id [0-9A-Fa-f]+ \([^,]+,\s*(\d+)\s*KB\)", flash_out)
        if not m:
            raise RuntimeError(f"Could not detect SPI flash size from reader output: {flash_out.strip()}")
        flash_kb = int(m.group(1))
        total_bytes = flash_kb * 1024
        print(f"  -> Detected SPI flash chip: {flash_kb} KB ({total_bytes // (1024 * 1024)} MB) on {port}")

        # Read 16-byte stock marker sector at 0x080F0000
        if out_marker:
            md_out = send_cmd(ser, "mdump 0x080F0000 16", timeout=3.0)
            mm = re.search(r"80F0000:\s*([0-9A-Fa-f]{2}(?:\s+[0-9A-Fa-f]{2}){15})", md_out)
            if mm:
                marker_bytes = bytes.fromhex(mm.group(1))
                with open(out_marker, "wb") as f:
                    f.write(marker_bytes)
                print(f"  -> Saved MCU marker sector (16 bytes) to {out_marker}")

        spi_data = None
        for baud in (500000, 115200):
            try:
                print(f"  -> Starting full SPI dump at {baud} baud...")
                spi_data = dump_spi_once(ser, total_bytes, baud)
                break
            except Exception as e:
                print(f"\n  [WARN] Dump at {baud} baud failed ({e}); retrying...", file=sys.stderr)

        if spi_data is None:
            raise RuntimeError("Failed to read SPI flash backup over serial.")

        tmp_path = out_spi + ".tmp"
        with open(tmp_path, "wb") as f:
            f.write(spi_data)
        os.replace(tmp_path, out_spi)
        print(f"  -> Saved verified SPI flash backup to {out_spi}")
    finally:
        ser.close()

if __name__ == "__main__":
    main()
EOF
chmod +x tools/dump_radio_backup.py

# 1. Check if a verified SPI backup already exists on disk (excluding hidden dot-folders)
VALID_SPI_BACKUP=""
if validate_spi_backup "$CANONICAL_SPI_BACKUP"; then
    VALID_SPI_BACKUP="$CANONICAL_SPI_BACKUP"
else
    while IFS= read -r -d '' candidate; do
        if validate_spi_backup "$candidate"; then
            cp -v "$candidate" "$CANONICAL_SPI_BACKUP"
            VALID_SPI_BACKUP="$CANONICAL_SPI_BACKUP"
            break
        fi
    done < <(find "$HOME" -maxdepth 4 -not -path '*/.*' -type f -name "*.bin" -print0 2>/dev/null)
fi

# 2. If no valid SPI backup exists yet, read it directly from the RT-950 Pro
if [[ -z "$VALID_SPI_BACKUP" ]]; then
    info "No existing verified RT-950 Pro SPI backup found. Preparing to dump SPI flash from radio..."
    info "Closing any running Ferrite Console instances to release serial port..."
    pkill -f -i ferrite 2>/dev/null || true
    sleep 1

    set_serial_runner

    # Check if radio is ALREADY sitting in Backup Reader mode; if not, build and flash reader image
    if "${SERIAL_RUNNER[@]}" tools/dump_radio_backup.py "$PORT" /dev/null --probe-only 2>/dev/null; then
        info "Radio is already in Backup Reader mode. Proceeding directly to SPI dump..."
    else
        info "Building Ferrite Backup Reader firmware (target/ferrite-reader.btf)..."
        bash tools/mkbtf.sh reader
        [[ -f "target/ferrite-reader.btf" ]] || die "Failed to build target/ferrite-reader.btf"

        read -rp "  Connect the RT-950 Pro via programming cable, turn it ON, and press [ENTER] to start SPI backup..."
        set_serial_runner

        info "Flashing Backup Reader image to radio..."
        "${SERIAL_RUNNER[@]}" tools/flash.py "$PORT" target/ferrite-reader.btf --progress
        info "Waiting 2 seconds for radio to enter Backup Reader mode..."
        sleep 2
    fi

    "${SERIAL_RUNNER[@]}" tools/dump_radio_backup.py "$PORT" "$CANONICAL_SPI_BACKUP" "$CANONICAL_MARKER_BACKUP"
    validate_spi_backup "$CANONICAL_SPI_BACKUP" || die "Downloaded SPI backup failed calibration sector (0xF000) validation."
    VALID_SPI_BACKUP="$CANONICAL_SPI_BACKUP"
fi

cp -v "$VALID_SPI_BACKUP" "$SESSION_BACKUP_DIR/radio_spi_backup.bin"
[[ -f "$CANONICAL_MARKER_BACKUP" ]] && cp -v "$CANONICAL_MARKER_BACKUP" "$SESSION_BACKUP_DIR/marker.bin"
info "Verified SPI flash backup ready: $VALID_SPI_BACKUP"

# ==============================================================================
step 7 "Converting Bootscreen Image to Lossless 16-Bit RGB565"
# ==============================================================================
cat << 'EOF' > tools/mk_bootscreen.py
#!/usr/bin/env python3
import struct, sys
from PIL import Image, ImageOps

W, H = 240, 320
MAX_BYTES = 96000

def encode_packbits_u16(pixels):
    out = bytearray()
    n = len(pixels)
    i = 0
    last_pct = -1
    while i < n:
        pct = (i * 100) // n
        if pct // 5 != last_pct // 5:
            last_pct = pct
            print(f"\r  -> RLE encoding progress: {pct:3d}%", end="", flush=True)
        run = 1
        while i + run < n and run < 129 and pixels[i + run] == pixels[i]:
            run += 1
        if run >= 2:
            out.append(128 + run - 2)
            out += struct.pack("<H", pixels[i])
            i += run
        else:
            start = i
            lit = 0
            while i < n and lit < 128:
                if i + 2 < n and pixels[i] == pixels[i + 1] == pixels[i + 2]:
                    break
                i += 1
                lit += 1
            out.append(lit - 1)
            for p in pixels[start:i]:
                out += struct.pack("<H", p)
    print("\r  -> RLE encoding progress: 100%   ")
    return bytes(out)

def to_rgb565_pixels(img, shift=0):
    raw = img.tobytes()
    pixels = []
    for j in range(0, len(raw), 3):
        r, g, b = raw[j], raw[j + 1], raw[j + 2]
        if r < 10 and g < 10 and b < 10:
            pixels.append(0)
        else:
            if shift:
                r = (r >> shift) << shift
                g = (g >> shift) << shift
                b = (b >> shift) << shift
            pixels.append(((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3))
    return pixels

def main():
    if len(sys.argv) < 2:
        print("Usage: mk_bootscreen.py <image_path> [fit|fill]", file=sys.stderr)
        sys.exit(1)

    src_path = sys.argv[1]
    mode = sys.argv[2] if len(sys.argv) > 2 else "fill"
    out_path = "crates/ferrite-ui/src/logo_rgb565.bin"

    base = Image.open(src_path).convert("RGB")
    if mode == "fit":
        base = ImageOps.pad(base, (W, H), method=Image.Resampling.LANCZOS, color=(0, 0, 0))
    else:
        base = ImageOps.fit(base, (W, H), method=Image.Resampling.LANCZOS, centering=(0.5, 0.5))

    for shift, label in (
        (0, "65,536 colors RGB565 (lossless)"),
        (1, "32,768 colors RGB555 (sharp, no blur)"),
        (2, "4,096 colors RGB444 (sharp, no blur)"),
    ):
        pixels = to_rgb565_pixels(base, shift=shift)
        rle = encode_packbits_u16(pixels)
        blob = b"RGB5" + struct.pack("<I", len(rle)) + rle
        if len(blob) <= MAX_BYTES:
            with open(out_path, "wb") as f:
                f.write(blob)
            print(f"  -> Generated {out_path}: {len(blob)} bytes, {label}, mode={mode}")
            return

    print("Error: Encoded image exceeds available MCU flash budget.", file=sys.stderr)
    sys.exit(1)

if __name__ == "__main__":
    main()
EOF
chmod +x tools/mk_bootscreen.py

.venv/bin/python tools/mk_bootscreen.py "$IMAGE_ABS" "$MODE_INPUT"
cp -v crates/ferrite-ui/src/logo_rgb565.bin "$SESSION_BACKUP_DIR/"

# ==============================================================================
step 8 "Patching UI Code & Compiling Custom Firmware (ferrite-tx.ffw)"
# ==============================================================================
info "Writing 16-bit RGB565 fullscreen renderer into crates/ferrite-ui/src/logo.rs..."
cat << 'EOF' > crates/ferrite-ui/src/logo.rs
use crate::font4::rle_row;
use crate::panel::{Panel, H, W};
use ferrite_core::part;

pub const SIZE: usize = 112;
pub const RING: usize = 0;
pub const WIND: usize = 1;

static FULLSCREEN_RGB565: &[u8] = include_bytes!("logo_rgb565.bin");

#[cfg(not(target_os = "none"))]
fn builtin() -> [&'static [u8]; 2] {
    [crate::assets::LOGO112_RING.bits, crate::assets::LOGO112_WIND.bits]
}

#[cfg(feature = "std")]
pub fn body() -> std::vec::Vec<u8> {
    std::vec![0u8; 4]
}

pub fn present() -> bool {
    (cfg!(not(target_os = "none")) && !part::has_reader()) || part::ok(&part::LOGO)
}

static BOOT_LOGO_ENABLED: core::sync::atomic::AtomicBool = core::sync::atomic::AtomicBool::new(true);

pub fn boot_logo_enabled() -> bool {
    BOOT_LOGO_ENABLED.load(core::sync::atomic::Ordering::Relaxed)
}

pub fn set_boot_logo_enabled(on: bool) {
    BOOT_LOGO_ENABLED.store(on, core::sync::atomic::Ordering::Relaxed);
}

pub fn is_fullscreen() -> bool {
    FULLSCREEN_RGB565.len() >= 8 && &FULLSCREEN_RGB565[0..4] == b"RGB5"
}

pub fn draw_fullscreen(lcd: &mut dyn Panel) {
    let data = FULLSCREEN_RGB565;
    if data.len() < 8 || &data[0..4] != b"RGB5" {
        return;
    }
    let rle_len = u32::from_le_bytes([data[4], data[5], data[6], data[7]]) as usize;
    let stream = &data[8..data.len().min(8 + rle_len)];

    lcd.window(0, 0, W - 1, H - 1);
    let mut row = [0u16; 240];
    let mut col = 0usize;
    let mut drawn = 0usize;
    let total = (W as usize) * (H as usize);
    let mut p = 0usize;

    while drawn < total && p < stream.len() {
        let ctrl = stream[p];
        p += 1;
        if ctrl >= 128 {
            if p + 2 > stream.len() {
                break;
            }
            let run = (ctrl as usize) - 128 + 2;
            let c = u16::from_le_bytes([stream[p], stream[p + 1]]);
            p += 2;
            for _ in 0..run {
                if drawn >= total {
                    break;
                }
                row[col] = c;
                col += 1;
                drawn += 1;
                if col == 240 {
                    lcd.push_buf(&row);
                    col = 0;
                }
            }
        } else {
            let lit = (ctrl as usize) + 1;
            for _ in 0..lit {
                if p + 2 > stream.len() || drawn >= total {
                    drawn = total;
                    break;
                }
                let c = u16::from_le_bytes([stream[p], stream[p + 1]]);
                p += 2;
                row[col] = c;
                col += 1;
                drawn += 1;
                if col == 240 {
                    lcd.push_buf(&row);
                    col = 0;
                }
            }
        }
    }
    while drawn < total {
        row[col] = 0;
        col += 1;
        drawn += 1;
        if col == 240 {
            lcd.push_buf(&row);
            col = 0;
        }
    }
}

pub struct Rows {
    start: u32,
    end: u32,
    pos: u32,
    win: [u8; 256],
    at: u32,
    n: usize,
    #[cfg(not(target_os = "none"))]
    host: Option<&'static [u8]>,
}

impl Rows {
    pub fn new(which: usize) -> Rows {
        let mut r = Rows {
            start: 0, end: 0, pos: 0, win: [0; 256], at: 0, n: 0,
            #[cfg(not(target_os = "none"))]
            host: None,
        };
        #[cfg(not(target_os = "none"))]
        if !part::has_reader() {
            r.host = Some(builtin()[which & 1]);
            return r;
        }
        let mut h = [0u8; 4];
        if part::read_body(&part::LOGO, 0, &mut h) && &h != b"FULL" && &h != b"RGB5" {
            let (lr, lw) = (u16::from_le_bytes([h[0], h[1]]) as u32, u16::from_le_bytes([h[2], h[3]]) as u32);
            (r.start, r.end) = if which == RING { (4, 4 + lr) } else { (4 + lr, 4 + lr + lw) };
        }
        r
    }

    pub fn next_row(&mut self, out: &mut [u8]) {
        let w = SIZE.min(out.len());
        #[cfg(not(target_os = "none"))]
        if let Some(b) = self.host {
            let mut p = self.pos as usize;
            rle_row(b, &mut p, w, out);
            self.pos = p as u32;
            return;
        }
        let len = self.end - self.start;
        if len == 0 {
            out[..w].fill(0);
            return;
        }
        if self.at + (self.n as u32) < len.min(self.pos + 128) || self.pos < self.at {
            let n = (len - self.pos).min(self.win.len() as u32) as usize;
            let ok = part::read_body(&part::LOGO, self.start + self.pos, &mut self.win[..n]);
            (self.at, self.n) = (self.pos, if ok { n } else { 0 });
        }
        let mut p = (self.pos - self.at) as usize;
        rle_row(&self.win[..self.n], &mut p, w, out);
        self.pos = self.at + p as u32;
    }
}
EOF

info "Patching crates/ferrite-ui/src/boot.rs..."
.venv/bin/python - << 'EOF'
path = "crates/ferrite-ui/src/boot.rs"
src = open(path).read()

old_frame = """pub fn frame(lcd: &mut impl Panel, b: &BootInfo, t: u32) {
    if !shows_card(b) {
        anim(lcd, t)
    }
}"""

new_frame = """pub fn frame(lcd: &mut impl Panel, b: &BootInfo, t: u32) {
    if crate::logo::is_fullscreen() && b.owner.is_none() {
        return;
    }
    if !shows_card(b) {
        anim(lcd, t)
    }
}"""

old_paint = """    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }"""

new_paint = """    if let (Some(o), None) = (b.owner, failed) {
        return card(lcd, b, &o, done, n, full);
    }
    if failed.is_none() && crate::logo::is_fullscreen() {
        if full {
            crate::logo::draw_fullscreen(lcd);
        }
        return;
    }"""

assert old_frame in src and old_paint in src, "Expected hooks not found in boot.rs"
src = src.replace(old_frame, new_frame, 1).replace(old_paint, new_paint, 1)
open(path, "w").write(src)
print("  -> boot.rs patched successfully.")
EOF

info "Patching Vantrix Menu, Bootscreen Toggle, Locator HUD & Field Watch..."
.venv/bin/python - << 'EOF'
import pathlib, sys

# --- 0. Patch crates/ferrite-app/src/settings.rs & persist.rs for persistent Vantrix settings ---
smatches = [m for m in pathlib.Path("crates").rglob("settings.rs") if "ferrite-app" in m.parts]
if smatches:
    spath = smatches[0]
    ssrc = spath.read_text(encoding="utf-8").replace("\r\n", "\n")
    assert "pub air_freq: bool," in ssrc and "air_freq: false," in ssrc, "air_freq not found in settings.rs"
    ssrc = ssrc.replace(
        "pub air_freq: bool,",
        "pub air_freq: bool,\n    pub vantrix_loc: bool,\n    pub vantrix_rly: bool,\n    pub vantrix_sm: bool,\n    pub vantrix_watch: bool,",
        1,
    ).replace(
        "air_freq: false,",
        "air_freq: false,\n        vantrix_loc: false,\n        vantrix_rly: false,\n        vantrix_sm: false,\n        vantrix_watch: false,",
        1,
    )
    spath.write_text(ssrc, encoding="utf-8", newline="\n")
    print("  -> settings.rs patched successfully (persistent Vantrix flags).")

pmatches = [m for m in pathlib.Path("crates").rglob("persist.rs") if "ferrite-app" in m.parts]
if pmatches:
    ppath = pmatches[0]
    psrc = ppath.read_text(encoding="utf-8").replace("\r\n", "\n")
    assert "theme_color, air_freq });" in psrc, "persist! tail not found in persist.rs"
    psrc = psrc.replace(
        "theme_color, air_freq });",
        "theme_color, air_freq, vantrix_loc, vantrix_rly, vantrix_sm, vantrix_watch });",
        1,
    )
    ppath.write_text(psrc, encoding="utf-8", newline="\n")
    print("  -> persist.rs patched successfully (persistent Vantrix flash layout).")

# --- 1. Patch crates/ferrite-app/src/screens/qmenu.rs with the "Vantrix" Menu ---
qmatches = [m for m in pathlib.Path("crates").rglob("qmenu.rs") if "screens" in m.parts]
if not qmatches:
    print("  -> screens/qmenu.rs not found, skipping Vantrix menu.")
    sys.exit(0)

qpath = qmatches[0]
qsrc = qpath.read_text(encoding="utf-8").replace("\r\n", "\n")

vantrix_qmenu_addon = """
// ==============================================================================
// Vantrix-HamPack950 Custom Field & Utility Menu (Author: Vantrix DN9ZH)
// ==============================================================================
use core::sync::atomic::{AtomicBool, AtomicU16, AtomicU32, AtomicU8, Ordering};

static VANTRIX_OPEN: AtomicBool = AtomicBool::new(false);
static VANTRIX_DRAWN: AtomicBool = AtomicBool::new(false);
static VANTRIX_SEL: AtomicU8 = AtomicU8::new(0);
static VANTRIX_LAST_MS: AtomicU32 = AtomicU32::new(0);
static VANTRIX_WATCH_MS: AtomicU32 = AtomicU32::new(0);
static VANTRIX_WARNED: AtomicBool = AtomicBool::new(false);
static VANTRIX_BATT_MV: AtomicU16 = AtomicU16::new(0);

pub(crate) static LOCATOR_HUD_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static RELAY_INFO_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static SMETER_DBM_ON: AtomicBool = AtomicBool::new(false);
pub(crate) static FIELD_WATCH_ON: AtomicBool = AtomicBool::new(false);

const V_BOX: (i32, i32, i32, i32) = (18, 72, 204, 168);
const V_ROWS: usize = 6;
const V_ROW_H: i32 = 21;
const V_IDLE_MS: u32 = 8000;
const V_WATCH_TIMEOUT_MS: u32 = 15 * 60 * 1000; // 15 min inactivity check-in

pub(crate) fn vantrix_is_open() -> bool {
    VANTRIX_OPEN.load(Ordering::Relaxed)
}

pub(crate) fn vantrix_touch(now: u32) {
    VANTRIX_WATCH_MS.store(now, Ordering::Relaxed);
    VANTRIX_WARNED.store(false, Ordering::Relaxed);
}

pub(crate) fn vantrix_sync_from_set(set: &crate::settings::Settings) {
    LOCATOR_HUD_ON.store(set.vantrix_loc, Ordering::Relaxed);
    RELAY_INFO_ON.store(set.vantrix_rly, Ordering::Relaxed);
    SMETER_DBM_ON.store(set.vantrix_sm, Ordering::Relaxed);
    FIELD_WATCH_ON.store(set.vantrix_watch, Ordering::Relaxed);
}

pub(crate) fn vantrix_note_batt(mv: u16) {
    if mv > 0 {
        let prev = VANTRIX_BATT_MV.swap(mv, Ordering::Relaxed);
        if prev != mv && vantrix_is_open() {
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
    }
}

pub(crate) fn vantrix_open(app: &mut App) {
    app.keys.kill(None);
    if app.toast.is_some_and(|t| t.center) {
        app.toast = None;
        app.drawn.popup_gone = true;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    VANTRIX_DRAWN.store(false, Ordering::Relaxed);
    VANTRIX_OPEN.store(true, Ordering::Relaxed);
    vantrix_touch(app.now);
}

pub(crate) fn vantrix_close(app: &mut App) {
    if VANTRIX_OPEN.swap(false, Ordering::Relaxed) {
        if VANTRIX_DRAWN.swap(false, Ordering::Relaxed) {
            app.drawn.qmenu_gone = true;
        }
    }
}

fn vantrix_toggle_row(app: &mut App, row: u8) {
    match row {
        0 => {
            app.set.boot_card = !app.set.boot_card;
            ferrite_ui::logo::set_boot_logo_enabled(!app.set.boot_card);
        }
        1 => {
            app.set.vantrix_loc = !app.set.vantrix_loc;
            LOCATOR_HUD_ON.store(app.set.vantrix_loc, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        2 => {
            app.set.vantrix_rly = !app.set.vantrix_rly;
            RELAY_INFO_ON.store(app.set.vantrix_rly, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        3 => {
            app.set.vantrix_sm = !app.set.vantrix_sm;
            SMETER_DBM_ON.store(app.set.vantrix_sm, Ordering::Relaxed);
            app.place = super::home::PlaceCache::NONE;
        }
        4 => {
            app.set.vantrix_watch = !app.set.vantrix_watch;
            FIELD_WATCH_ON.store(app.set.vantrix_watch, Ordering::Relaxed);
            vantrix_touch(app.now);
        }
        _ => {}
    }
}

pub(crate) fn vantrix_key_down(app: &mut App, key: Key) -> bool {
    vantrix_touch(app.now);
    if !vantrix_is_open() {
        return false;
    }
    if key == Key::PTT {
        vantrix_close(app);
        return false;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    app.keys.kill(Some(key));
    let sel = VANTRIX_SEL.load(Ordering::Relaxed);
    match key {
        Key::Ptt(k) => {
            app.ptt_block |= ptt_bit(k);
        }
        Key::Up => {
            let next = if sel == 0 { (V_ROWS - 1) as u8 } else { sel - 1 };
            VANTRIX_SEL.store(next, Ordering::Relaxed);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        Key::Down => {
            let next = (sel + 1) % (V_ROWS as u8);
            VANTRIX_SEL.store(next, Ordering::Relaxed);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        Key::Menu | Key::Right | Key::Left => {
            vantrix_toggle_row(app, sel);
            VANTRIX_DRAWN.store(false, Ordering::Relaxed);
        }
        _ => vantrix_close(app),
    }
    true
}

pub(crate) fn vantrix_knob(app: &mut App, d: i32) -> bool {
    vantrix_touch(app.now);
    if !vantrix_is_open() {
        return false;
    }
    VANTRIX_LAST_MS.store(app.now, Ordering::Relaxed);
    let sel = VANTRIX_SEL.load(Ordering::Relaxed) as i32;
    let n = V_ROWS as i32;
    let next = (sel + d).rem_euclid(n) as u8;
    VANTRIX_SEL.store(next, Ordering::Relaxed);
    VANTRIX_DRAWN.store(false, Ordering::Relaxed);
    true
}

pub(crate) fn vantrix_tick(app: &mut App) {
    if vantrix_is_open() {
        let last = VANTRIX_LAST_MS.load(Ordering::Relaxed);
        if app.now.wrapping_sub(last) >= V_IDLE_MS || app.dark() || app.locked() || !matches!(app.screen, Screen::Home) {
            vantrix_close(app);
        }
    }
    if FIELD_WATCH_ON.load(Ordering::Relaxed) {
        let start = VANTRIX_WATCH_MS.load(Ordering::Relaxed);
        if start == 0 {
            VANTRIX_WATCH_MS.store(app.now, Ordering::Relaxed);
        } else if app.now.wrapping_sub(start) >= V_WATCH_TIMEOUT_MS && !VANTRIX_WARNED.swap(true, Ordering::Relaxed) {
            app.show_toast(b"Vantrix Watch", b"15m Check-In!", false);
        }
    }
}

fn vantrix_draw(app: &mut App, lcd: &mut impl Panel) {
    if !vantrix_is_open() || VANTRIX_DRAWN.load(Ordering::Relaxed) {
        return;
    }
    let (x, y, bw, bh) = V_BOX;
    let sel = VANTRIX_SEL.load(Ordering::Relaxed) as usize;
    vantrix_sync_from_set(&app.set);
    let boot_rgb = !app.set.boot_card;
    let loc_on = app.set.vantrix_loc;
    let rly_on = app.set.vantrix_rly;
    let sm_on = app.set.vantrix_sm;
    let watch_on = app.set.vantrix_watch;

    let mv = VANTRIX_BATT_MV.load(Ordering::Relaxed);
    let mut batt_buf = Buf::<8>::new();
    if mv > 0 {
        let v = mv / 1000;
        let d = (mv % 1000) / 10;
        if d < 10 {
            let _ = uwrite!(batt_buf, "{}.0{}V", v, d);
        } else {
            let _ = uwrite!(batt_buf, "{}.{}V", v, d);
        }
    } else {
        batt_buf.set(b"--.-V");
    }

    let items: [(&[u8], &[u8], u16); V_ROWS] = [
        (b"Bootscreen", if boot_rgb { b"RGB565" } else { b"Owner" }, if boot_rgb { GREEN } else { TEXT }),
        (b"Locator HUD", if loc_on { b"ON" } else { b"OFF" }, if loc_on { GREEN } else { SUB }),
        (b"Relay Info", if rly_on { b"ON" } else { b"OFF" }, if rly_on { GREEN } else { SUB }),
        (b"S-Meter dBm", if sm_on { b"ON" } else { b"OFF" }, if sm_on { GREEN } else { SUB }),
        (b"Field Watch", if watch_on { b"15m" } else { b"OFF" }, if watch_on { GREEN } else { SUB }),
        (b"Battery", batt_buf.as_bytes(), AMBER),
    ];

    canvas::banded_over(lcd, x, y, bw, bh, |b| {
        b.fill_r(x, y, bw, bh, 4, BLUE);
        b.fill_r(x + 1, y + 1, bw - 2, bh - 2, 3, TOAST);
        // Header bar: [ Vantrix   DN9ZH ] right-aligned together
        b.fill(x + 2, y + 2, bw - 4, 22, FOCUS);
        b.fill(x + 2, y + 24, bw - 4, 1, BLUE);
        w::field(b, x + 8, bw - 16, y + 2, y + 24, y + 17, b"Vantrix   DN9ZH", const { &w::st(&UI_12B, BLUE, FOCUS, Align::Right) });

        for (i, (name, val, fg)) in items.iter().enumerate() {
            let ry = y + 28 + (i as i32) * V_ROW_H;
            let active = i == sel;
            let row_bg = if active { AMBER } else { TOAST };
            let name_fg = if active { BLUE_FG } else { TEXT };
            let val_fg = if active { BLUE_FG } else { *fg };
            if active {
                b.fill(x + 3, ry, bw - 6, V_ROW_H, row_bg);
            }
            let base = ry + 15;
            w::field(b, x + 10, 118, ry, ry + V_ROW_H, base, name, &w::st(&UI_12B, name_fg, row_bg, Align::Left));
            w::field(b, x + bw - 66, 56, ry, ry + V_ROW_H, base, val, &w::st(&UI_12B, val_fg, row_bg, Align::Right));
        }
    });
    VANTRIX_DRAWN.store(true, Ordering::Relaxed);
}
"""

# Hook Vantrix menu into qmenu's lifecycle functions
assert "pub(crate) fn expire(app: &mut App) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn expire(app: &mut App) {",
    "pub(crate) fn expire(app: &mut App) {\n    vantrix_tick(app);",
    1,
)
assert "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    "pub(crate) fn key_down(app: &mut App, key: Key) -> bool {\n    if vantrix_key_down(app, key) { return true; }\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    1,
)
assert "pub(crate) fn knob(app: &mut App, d: i32) -> bool {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn knob(app: &mut App, d: i32) -> bool {\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    "pub(crate) fn knob(app: &mut App, d: i32) -> bool {\n    if vantrix_knob(app, d) { return true; }\n    let Some(q) = app.qmenu.as_mut() else { return false };",
    1,
)
assert "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {\n    let Some(mut q) = app.qmenu else { return };",
    "pub(crate) fn draw(app: &mut App, lcd: &mut impl Panel) {\n    if vantrix_is_open() { vantrix_draw(app, lcd); return; }\n    let Some(mut q) = app.qmenu else { return };",
    1,
)
assert "pub(crate) fn unseen(app: &mut App) {" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn unseen(app: &mut App) {",
    "pub(crate) fn unseen(app: &mut App) {\n    VANTRIX_DRAWN.store(false, Ordering::Relaxed);",
    1,
)
assert "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some()\n}" in qsrc
qsrc = qsrc.replace(
    "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some()\n}",
    "pub(crate) fn frozen(app: &App) -> bool {\n    app.qmenu.is_some() || vantrix_is_open()\n}",
    1,
)
assert "let (x, y, bw, bh) = BOX;" in qsrc
qsrc = qsrc.replace(
    "    let (x, y, bw, bh) = BOX;\n    if super::home::uncover(app, lcd, BOX) {",
    "    let (x, y, bw, bh) = if app.qmenu.is_some() { BOX } else { V_BOX };\n    if super::home::uncover(app, lcd, (x, y, bw, bh)) {",
    1,
)

# Insert addon before #[cfg(test)] or at end of file
if "#[cfg(test)]" in qsrc:
    qsrc = qsrc.replace("#[cfg(test)]", vantrix_qmenu_addon + "\n#[cfg(test)]", 1)
else:
    qsrc = qsrc + "\n" + vantrix_qmenu_addon

qpath.write_text(qsrc, encoding="utf-8", newline="\n")
print("  -> screens/qmenu.rs patched successfully (Vantrix Menu).")

# --- 1b. Patch crates/ferrite-app/src/screens/mod.rs so battery_mv updates on every frame ---
mmatches = [m for m in pathlib.Path("crates").rglob("mod.rs") if "screens" in m.parts]
if mmatches:
    mpath = mmatches[0]
    msrc = mpath.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "self.note_device(dev);" in msrc:
        msrc = msrc.replace(
            "self.note_device(dev);",
            "self.note_device(dev);\n        qmenu::vantrix_sync_from_set(&self.set);\n        qmenu::vantrix_note_batt(dev.battery_mv);",
            1,
        )
        mpath.write_text(msrc, encoding="utf-8", newline="\n")
        print("  -> screens/mod.rs patched successfully (live battery_mv).")

# --- 2. Patch crates/ferrite-app/src/screens/home.rs ---
hmatches = [m for m in pathlib.Path("crates").rglob("home.rs") if "screens" in m.parts]
if not hmatches:
    print("  -> screens/home.rs not found, skipping.")
    sys.exit(0)

hpath = hmatches[0]
hsrc = hpath.read_text(encoding="utf-8").replace("\r\n", "\n")

old_place = """fn place_get(app: &App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Option<(u32, Option<(u32, u16)>)> {
    let sl = &app.slots[s as usize];
    let num = sl.ch.filter(|_| s == app.active && sl.on_channel() && !live.slots[s as usize].scanning && card_kind(app, s) == 0)?.num;
    let here = super::zones::here(store)?;
    let key = Mix::new().h(&(here.lat / 10_000)).h(&(here.lon / 10_000)).h(&store.chan_version()).h(&num).get() | 1;
    let c = app.place;
    let p = if c.key == key { c.has.then_some((c.m, c.deg)) } else { store.position(num).map(|p| super::lists::dist_bearing(here, p)) };
    Some((key, p))
}

fn place_buf(p: Option<(u32, u16)>, units: u8) -> Buf<12> {
    let mut b = Buf::new();
    if let Some((m, deg)) = p {
        super::lists::place_text(m, deg, units, &mut b);
    }
    b
}"""

new_place = """fn vantrix_hud_on() -> bool {
    super::qmenu::LOCATOR_HUD_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_relay_on() -> bool {
    super::qmenu::RELAY_INFO_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_smeter_on() -> bool {
    super::qmenu::SMETER_DBM_ON.load(core::sync::atomic::Ordering::Relaxed)
}

fn vantrix_any_hud() -> bool {
    vantrix_hud_on() || vantrix_relay_on() || vantrix_smeter_on()
}

fn place_get(app: &App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Option<(u32, Option<(u32, u16)>)> {
    let sl = &app.slots[s as usize];
    if s != app.active || live.slots[s as usize].scanning || card_kind(app, s) != 0 {
        return None;
    }
    if !vantrix_any_hud() && !sl.on_channel() {
        return None;
    }
    let here = super::zones::here(store);
    let num = sl.ch.filter(|_| sl.on_channel()).map(|c| c.num).unwrap_or(u16::MAX);
    let flags: u8 = (vantrix_hud_on() as u8)
        | ((vantrix_relay_on() as u8) << 1)
        | ((vantrix_smeter_on() as u8) << 2);
    let lv = &live.slots[s as usize];
    let rssi_tag: i16 = if vantrix_smeter_on() && lv.squelch_open { lv.rssi } else { 0 };
    let cfg = sl.cfg();
    let key = Mix::new()
        .h(&here.map(|p| p.lat / 10_000).unwrap_or(0))
        .h(&here.map(|p| p.lon / 10_000).unwrap_or(0))
        .h(&store.chan_version())
        .h(&num)
        .h(&flags)
        .h(&rssi_tag)
        .h(&cfg.offset)
        .h(&cfg.tx_tone)
        .get()
        | 1;
    let c = app.place;
    let p = if c.key == key {
        c.has.then_some((c.m, c.deg))
    } else if let Some(h) = here {
        if num != u16::MAX {
            store.position(num).map(|p| super::lists::dist_bearing(h, p)).or_else(|| {
                if vantrix_hud_on() {
                    nearest_target(app, h)
                } else {
                    None
                }
            })
        } else if vantrix_hud_on() {
            nearest_target(app, h)
        } else {
            None
        }
    } else {
        None
    };
    Some((key, p))
}

fn nearest_target(app: &App, here: crate::data::Pos) -> Option<(u32, u16)> {
    if app.set.fixed_on && (app.set.fixed.lat != 0 || app.set.fixed.lon != 0) {
        let d = super::lists::dist_bearing(here, app.set.fixed);
        if d.0 > 0 {
            return Some(d);
        }
    }
    None
}

fn place_buf(p: Option<(u32, u16)>, units: u8) -> Buf<12> {
    let mut b = Buf::new();
    if let Some((m, deg)) = p {
        super::lists::place_text(m, deg, units, &mut b);
    }
    b
}"""

old_place_fn = """pub(crate) fn place(app: &mut App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Buf<12> {
    let got = place_get(app, s, live, store);
    if let Some((key, p)) = got {
        let (m, deg) = p.unwrap_or((0, 0));
        app.place = PlaceCache { key, m, deg, has: p.is_some() };
    }
    place_buf(got.and_then(|g| g.1), app.set.units)
}"""

new_place_fn = """pub(crate) fn place(app: &mut App, s: u8, live: &LiveAll, store: &impl ChannelStore) -> Buf<12> {
    let got = place_get(app, s, live, store);
    if let Some((key, p)) = got {
        let (m, deg) = p.unwrap_or((0, 0));
        app.place = PlaceCache { key, m, deg, has: p.is_some() };
    }
    let mut out = Buf::<12>::new();
    let lv = &live.slots[s as usize];
    if vantrix_smeter_on() && lv.squelch_open && s == app.active {
        let s_unit = (((lv.rssi + 127).max(0) as u16) / 6).min(9);
        if lv.rssi > -73 {
            let over = ((lv.rssi + 73).max(0) as u16).min(60);
            let _ = uwrite!(out, "S9+{} {}dB", over, lv.rssi);
        } else {
            let _ = uwrite!(out, "S{} {}dBm", s_unit, lv.rssi);
        }
        return out;
    }
    if vantrix_relay_on() && s == app.active {
        let cfg = app.slots[s as usize].cfg();
        if cfg.split {
            out.push(b"SPLIT ");
        } else if cfg.offset != 0 {
            let khz = cfg.offset / 100;
            let sign = if khz > 0 { b"+" as &[u8] } else { b"-" };
            let ak = khz.unsigned_abs();
            out.push(sign);
            if ak >= 1000 {
                let _ = uwrite!(out, "{}.{}M", ak / 1000, (ak % 1000) / 100);
            } else {
                let _ = uwrite!(out, "{}k", ak);
            }
        } else {
            out.push(b"SIMP");
        }
        if cfg.tx_tone != 0 {
            let _ = uwrite!(out, " T{}", cfg.tx_tone / 10);
        }
        return out;
    }
    if vantrix_hud_on() && got.is_some() {
        if let Some(here) = super::zones::here(store) {
            let g = super::lists::grid(here);
            out.push(&g);
            if let Some((_, deg)) = got.and_then(|x| x.1) {
                out.push(b" ");
                out.push(super::lists::compass_name(deg).as_bytes());
            }
            return out;
        }
    }
    place_buf(got.and_then(|g| g.1), app.set.units)
}"""

old_draw_card = """fn draw_card(app: &mut App, lcd: &mut canvas::Band, cx: &Cx<impl ChannelStore>, s: u8) {"""
new_draw_card = """fn draw_card(app: &mut App, lcd: &mut canvas::Band, cx: &Cx<impl ChannelStore>, s: u8) {
    super::qmenu::vantrix_note_batt(cx.dev.battery_mv);"""

old_digit = """            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""
new_digit = """            (Key::Digit(0), Long) => super::qmenu::vantrix_open(app),
            (Key::Digit(d), Long) => super::nav::hold_digit(app, d, store),"""

assert old_place in hsrc and old_place_fn in hsrc and old_digit in hsrc and old_draw_card in hsrc, "Expected hooks not found in screens/home.rs"
hsrc = (
    hsrc.replace(old_place, new_place, 1)
    .replace(old_place_fn, new_place_fn, 1)
    .replace(old_digit, new_digit, 1)
    .replace(old_draw_card, new_draw_card, 1)
)
hpath.write_text(hsrc, encoding="utf-8", newline="\n")
print("  -> screens/home.rs patched successfully (Vantrix Menu, Relay Info, S-Meter & Battery).")
EOF

info "Compiling Rust firmware and packaging target/ferrite-tx.ffw..."
bash tools/mkbtf.sh tx

[[ -f "target/ferrite-tx.ffw" ]] || die "Compilation failed: target/ferrite-tx.ffw was not produced."
cp -v target/ferrite-tx.ffw "$SESSION_BACKUP_DIR/ferrite-tx-$TIMESTAMP.ffw"
info "Firmware compiled and archived in $SESSION_BACKUP_DIR."

# ==============================================================================
step 9 "Flashing Custom Firmware with Verified SPI Backup"
# ==============================================================================
info "Closing any open Ferrite Console instances to release serial port..."
pkill -f -i ferrite 2>/dev/null || true
sleep 1

set_serial_runner

# If the radio is still in Backup Reader mode, trigger its reboot command right as flash.py starts
if "${SERIAL_RUNNER[@]}" tools/dump_radio_backup.py "$PORT" /dev/null --probe-only 2>/dev/null; then
    info "Triggering reboot from Backup Reader into bootloader and flashing target/ferrite-tx.ffw..."
    (sleep 0.6 && "${SERIAL_RUNNER[@]}" tools/dump_radio_backup.py "$PORT" /dev/null --reboot-only 2>/dev/null) &
    REBOOT_PID=$!
    "${SERIAL_RUNNER[@]}" tools/flash.py "$PORT" target/ferrite-tx.ffw --backup "$VALID_SPI_BACKUP" --dev-unsigned --progress
    wait "$REBOOT_PID" 2>/dev/null || true
else
    read -rp "  Ensure the RT-950 Pro is connected and turned ON, then press [ENTER] to flash..."
    info "Flashing target/ferrite-tx.ffw with verified SPI backup ($VALID_SPI_BACKUP)..."
    "${SERIAL_RUNNER[@]}" tools/flash.py "$PORT" target/ferrite-tx.ffw --backup "$VALID_SPI_BACKUP" --dev-unsigned --progress
fi

printf "\n==============================================================================\n"
printf "[COMPLETE | 100%%] Setup, SPI backup, RGB565 conversion, compile & flash done!\n"
printf "  Permanent SPI backup : %s\n" "$VALID_SPI_BACKUP"
printf "  Marker sector backup : %s\n" "$CANONICAL_MARKER_BACKUP"
printf "  Session backup dir   : %s\n" "$SESSION_BACKUP_DIR"
printf "  Compiled firmware    : %s/target/ferrite-tx.ffw\n" "$WORK_DIR"
printf "==============================================================================\n"