#!/usr/bin/env bash
#
# Astrial H15 first flash
# System Electronics - Hailo-15 Development Platform
#
# Prepares an Ubuntu host (native or WSL) for the first flash of an Astrial H15
# and then, if you agree, writes the SPI-NOR and installs the operating system
# with you, step by step.
#
# It can be run again at any time: what is already installed is found, and you
# choose whether to use it or to install it again.
#
# Usage: bash astrial-h15-first-flash.sh [options]
#   --version vX.Y.Z     release to use (default: asked, the latest one proposed)
#   --dir PATH           working folder (default: ~/astrial/flashing)
#   --archive PATH       release archive you already downloaded
#   --wheel PATH         hailo15_board_tools wheel
#   --serial DEVICE      serial port (default: asked or auto-detected)
#   --prepare-only       prepare the host and stop before flashing
#   -h, --help           show this help

set -euo pipefail

REPO_URL="https://github.com/System-Electronics/meta-sysele-astrial-h15"
HAILO_URL="https://hailo.ai/developer-zone/software-downloads/"
APT_PACKAGES=(curl tar python3 python3-venv u-boot-tools picocom)

VERSION=""
WORK_DIR="$HOME/astrial/flashing"
ARCHIVE=""
WHEEL=""
SERIAL_DEVICE=""
PREPARE_ONLY=0

if [ -t 1 ]; then
    BOLD=$'\e[1m'; RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; RESET=$'\e[0m'
else
    BOLD=""; RED=""; GREEN=""; YELLOW=""; RESET=""
fi

step() { printf '\n%s== %s%s\n' "$BOLD" "$*" "$RESET"; }
ok()   { printf '%s[ok]%s %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '%s[!]%s %s\n' "$YELLOW" "$RESET" "$*"; }
die()  { printf '%s[error]%s %s\n' "$RED" "$RESET" "$*" >&2; exit 1; }

# confirm "question" : true only on an explicit yes
confirm() {
    local answer
    read -r -p "$1 [y/N] " answer || return 1
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

pause() { read -r -p "$1 Press Enter to continue (Ctrl+C to quit). " _ || exit 1; }

# keep_existing "what was found" : false only if the user asks to install it again
keep_existing() {
    local answer
    ok "$1"
    [ "${KEEP_ALL:-0}" = "1" ] && return 0
    read -r -p "     Press Enter to use it, or type r to delete it and install it again: " answer || return 0
    [[ ! "$answer" =~ ^[Rr]$ ]]
}

is_wsl() { grep -qi microsoft /proc/version 2>/dev/null; }

usage() { sed -n '/^# Usage:/,/--help/p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --version|--dir|--archive|--wheel|--serial)
            [ $# -ge 2 ] || die "$1 needs a value"
            case "$1" in
                --version) VERSION="$2" ;;
                --dir)     WORK_DIR="$2" ;;
                --archive) ARCHIVE="$2" ;;
                --wheel)   WHEEL="$2" ;;
                --serial)  SERIAL_DEVICE="$2" ;;
            esac
            shift 2 ;;
        --prepare-only) PREPARE_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1 (see --help)" ;;
    esac
done

[ "$(id -u)" -ne 0 ] || die "Run this script as your normal user, not with sudo. It asks for sudo when it needs it."

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mkdir -p "$WORK_DIR"
WORK_DIR=$(cd "$WORK_DIR" && pwd)

# Folders where a file downloaded with a browser may be.
download_dirs() {
    local dir
    for dir in "$WORK_DIR" "$SCRIPT_DIR" "$PWD" "$HOME/Downloads" /mnt/c/Users/*/Downloads; do
        [ -d "$dir" ] && printf '%s\n' "$dir"
    done
}

# find_download PATTERN : newest matching file of the first download folder that has one
find_download() {
    local dir file
    while IFS= read -r dir; do
        file=$(find "$dir" -maxdepth 1 -type f -name "$1" 2>/dev/null | sort -V | tail -1)
        if [ -n "$file" ]; then
            printf '%s\n' "$file"
            return 0
        fi
    done < <(download_dirs)
    return 1
}

# ---------------------------------------------------------------------------
step "1/5  System packages"

command -v apt-get >/dev/null || die "This script supports Ubuntu and Debian based systems only."

missing=()
for package in "${APT_PACKAGES[@]}"; do
    dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q "install ok installed" || missing+=("$package")
done

if [ ${#missing[@]} -gt 0 ]; then
    warn "Missing packages: ${missing[*]}"
    confirm "Install them now with sudo apt-get?" || die "Install them and run the script again."
    sudo apt-get update
    sudo apt-get install -y "${missing[@]}"
fi
ok "System packages installed"

# ---------------------------------------------------------------------------
step "2/5  Astrial H15 release"

# Started from inside an extracted release: use those files.
if [ -z "$VERSION" ] && [ -z "$ARCHIVE" ] && [ -f "$SCRIPT_DIR/hailo15_uart_recovery_fw.bin" ]; then
    RELEASE_DIR="$SCRIPT_DIR"
    ok "Using the release files next to this script"
else
    if [ -z "$VERSION" ] && [ -n "$ARCHIVE" ]; then
        VERSION=$(basename "$ARCHIVE" | sed -n 's/^astrial-h15-yocto-build-\(.*\)\.tar\.gz$/\1/p')
        [ -n "$VERSION" ] || die "Cannot read the version from the archive name, add --version."
    fi

    # release_exists TAG : already extracted here, or published on GitHub
    release_exists() {
        [ -f "$WORK_DIR/$1/release/hailo15_uart_recovery_fw.bin" ] && return 0
        curl -fsSI --connect-timeout 15 -o /dev/null "$REPO_URL/releases/tag/$1" 2>/dev/null
    }

    if [ -n "$VERSION" ]; then
        [ -n "$ARCHIVE" ] || release_exists "$VERSION" \
            || die "Release $VERSION not found. The published ones are listed here:
    $REPO_URL/releases"
    else
        latest_url=$(curl -fsSL --connect-timeout 15 -o /dev/null -w '%{url_effective}' "$REPO_URL/releases/latest" || true)
        case "$latest_url" in
            */releases/tag/*) default="${latest_url##*/}" ;;
            *)
                # Offline: offer the newest release already extracted.
                default=$(find "$WORK_DIR" -mindepth 2 -maxdepth 2 -type d -path '*/v*/release' \
                    | sed 's|/release$||; s|.*/||' | sort -V | tail -1)
                [ -n "$default" ] || die "Cannot reach GitHub. Download the release archive from
    $REPO_URL/releases
and run the script again with --archive PATH."
                warn "Cannot reach GitHub, only releases already here can be used." ;;
        esac

        echo "Releases: $REPO_URL/releases"
        while [ -z "$VERSION" ]; do
            read -r -p "Which release? Press Enter for $default: " answer || answer=""
            answer="${answer:-$default}"
            [[ "$answer" == v* ]] || answer="v$answer"
            if release_exists "$answer"; then
                VERSION="$answer"
            else
                warn "Release $answer not found."
            fi
        done
    fi

    RELEASE_DIR="$WORK_DIR/$VERSION/release"
    name="astrial-h15-yocto-build-$VERSION.tar.gz"

    if [ -f "$RELEASE_DIR/hailo15_uart_recovery_fw.bin" ] \
        && keep_existing "Release $VERSION is already installed in $RELEASE_DIR"; then
        # Whoever keeps the release does not want to be asked about the rest again.
        KEEP_ALL=1
    else
        # An archive downloaded by a previous run is not downloaded again.
        [ -n "$ARCHIVE" ] || [ ! -f "$WORK_DIR/$VERSION/$name" ] || ARCHIVE="$WORK_DIR/$VERSION/$name"
        [ -n "$ARCHIVE" ] || ARCHIVE=$(find_download "$name" || true)
        if [ -z "$ARCHIVE" ]; then
            ARCHIVE="$WORK_DIR/$VERSION/$name"
            mkdir -p "$WORK_DIR/$VERSION"
            echo "Downloading $name (more than 1 GB)..."
            curl -fL --connect-timeout 15 -C - -o "$ARCHIVE.part" "$REPO_URL/releases/download/$VERSION/$name" \
                || die "Download failed. Run the script again to resume it."
            mv "$ARCHIVE.part" "$ARCHIVE"
            # Not every release publishes a checksum.
            if checksum=$(curl -fsSL --connect-timeout 15 "$REPO_URL/releases/download/$VERSION/$name.md5" 2>/dev/null); then
                [ "$(md5sum "$ARCHIVE" | cut -d' ' -f1)" = "${checksum%% *}" ] \
                    || { rm -f "$ARCHIVE"; die "Checksum mismatch, the archive was removed. Run the script again."; }
                ok "Checksum verified"
            fi
        else
            [ -f "$ARCHIVE" ] || die "Archive not found: $ARCHIVE"
            ok "Using the archive $ARCHIVE"
        fi

        echo "Extracting..."
        rm -rf "$RELEASE_DIR.tmp"
        mkdir -p "$RELEASE_DIR.tmp"
        tar -xzf "$ARCHIVE" -C "$RELEASE_DIR.tmp" \
            || die "Cannot extract $ARCHIVE. Delete it and run the script again."
        [ -f "$RELEASE_DIR.tmp/hailo15_uart_recovery_fw.bin" ] \
            || die "$ARCHIVE does not look like an Astrial H15 release."
        rm -rf "$RELEASE_DIR"
        mv "$RELEASE_DIR.tmp" "$RELEASE_DIR"
        ok "Release $VERSION extracted in $RELEASE_DIR"
    fi
fi

[ -f "$RELEASE_DIR/program_spi_flash.sh" ] || die "program_spi_flash.sh is missing from $RELEASE_DIR"

# ---------------------------------------------------------------------------
step "3/5  Hailo board tools"

# The release states which version it needs.
TOOLS_VERSION=$(sed -n 's/^HAILO_BOARD_TOOLS_VERSION="\(.*\)"$/\1/p' "$RELEASE_DIR/program_spi_flash.sh")
[ -n "$TOOLS_VERSION" ] || die "Cannot read the board tools version from program_spi_flash.sh"

# Any patch release of that line will do: the Developer Zone only offers the latest one.
TOOLS_LINE="${TOOLS_VERSION%.*}"

# What depends on the Hailo line is set here, everything else comes from the
# release. A new line starts from these values: add a case for what differs.
package_pattern="hailo_vision_processor_sw_package_${TOOLS_LINE}.*_hailo15h*.tar.gz"
wheel_pattern="hailo15_board_tools-${TOOLS_LINE}.*-py3-none-any.whl"
python_min="3.9"   # older interpreters cannot install the board tools dependencies
case "$TOOLS_LINE" in
    1.12) ;;
    *) warn "This installer has not been tested with Hailo $TOOLS_LINE yet." ;;
esac

python3 -c 'import sys; sys.exit(sys.version_info < tuple(map(int, sys.argv[1].split("."))))' "$python_min" \
    || die "Python $python_min or newer is required: use a newer Ubuntu."

# One environment per Hailo line, so releases of different lines can live side by side.
VENV="$WORK_DIR/hailo15_env_$TOOLS_LINE"
PACKAGE_DIR="$WORK_DIR/hailo_package"

compatible() { [[ "$1" == "$TOOLS_LINE".* ]]; }

installed_version() {
    [ -x "$VENV/bin/python3" ] || return 0
    "$VENV/bin/python3" -c "from importlib.metadata import version; print(version('hailo15_board_tools'))" 2>/dev/null || true
}

# find_extracted : wheel taken out of a Hailo package by a previous run
find_extracted() {
    [ -d "$PACKAGE_DIR" ] || return 0
    find "$PACKAGE_DIR" -type f -name "$wheel_pattern" | sort -V | tail -1
}

hailo_instructions() {
    cat >&2 <<EOF

This release does not include the hailo15_board_tools $TOOLS_LINE wheel. Take it from Hailo:

  1. Log in to the Hailo Developer Zone (free account):
     $HAILO_URL
  2. Download the Vision Processor Software Package $TOOLS_LINE.x for Hailo-15H
     (not a package from the Accelerators section).
  3. Leave the downloaded archive in your Downloads folder, the Windows one
     is fine too. There is no need to extract it.
  4. Run this script again.

If you already have the wheel, pass it with --wheel PATH.
EOF
}

[ -z "$WHEEL" ] || [ -f "$WHEEL" ] || die "Wheel not found: $WHEEL"

if [ -z "$WHEEL" ] && compatible "$(installed_version)" \
    && keep_existing "hailo15_board_tools $(installed_version) is already installed in $VENV"; then
    :
else
    # A wheel shipped with the release comes first.
    [ -n "$WHEEL" ] || WHEEL=$(find "$RELEASE_DIR" -maxdepth 1 -type f -name "$wheel_pattern" -print -quit)
    [ -n "$WHEEL" ] || WHEEL=$(find_download "$wheel_pattern" || true)
    [ -n "$WHEEL" ] || WHEEL=$(find_extracted)

    if [ -z "$WHEEL" ]; then
        package=$(find_download "$package_pattern" || true)
        if [ -n "$package" ]; then
            echo "Taking the wheel out of $package (this reads the whole archive, be patient)..."
            # Extracted aside first: an interrupted run must not leave a truncated wheel.
            rm -rf "$PACKAGE_DIR.tmp"
            mkdir -p "$PACKAGE_DIR.tmp"
            tar -xzf "$package" -C "$PACKAGE_DIR.tmp" --wildcards "*$wheel_pattern" \
                || die "No hailo15_board_tools $TOOLS_LINE wheel inside $package"
            mkdir -p "$PACKAGE_DIR"
            cp -a "$PACKAGE_DIR.tmp/." "$PACKAGE_DIR/"
            rm -rf "$PACKAGE_DIR.tmp"
            WHEEL=$(find_extracted)
        fi
    fi

    [ -n "$WHEEL" ] || { hailo_instructions; exit 2; }

    ok "Wheel: $WHEEL"
    # The old environment is removed only now that there is a wheel to replace it.
    rm -rf "$VENV"
    python3 -m venv "$VENV"
    # tftpy is used by tftp_server.py, to install the operating system afterwards.
    "$VENV/bin/pip" install --quiet "$WHEEL" tftpy
    compatible "$(installed_version)" \
        || die "The installed board tools are not version $TOOLS_LINE.x. Check the wheel."
    ok "hailo15_board_tools $(installed_version) installed in $VENV"
fi

# ---------------------------------------------------------------------------
step "4/5  Flash the bootloader (SPI-NOR)"

resume_hint() {
    echo "When you are ready, run the script again: it finds what is installed and gets back here."
}

serial_ports() {
    local port
    for port in /dev/ttyUSB* /dev/ttyACM*; do
        [ -e "$port" ] && printf '%s\n' "$port"
    done
    return 0
}

wsl_serial_help() {
    cat <<EOF

On WSL, the USB-to-serial adapter must be attached to Linux. In a Windows
PowerShell (usbipd: "winget install usbipd" if you do not have it):

    usbipd list                          find the BUSID of the serial adapter
    usbipd bind --busid <BUSID>          once only, as administrator
    usbipd attach --wsl --busid <BUSID>  every time the adapter is plugged in

EOF
}

find_windows_tool() {
    command -v "$1" 2>/dev/null || ls "$2" 2>/dev/null | head -1 || true
}

# serial_candidates : "BUSID|VID:PID|NAME|STATE" for each USB serial adapter usbipd lists
serial_candidates() {
    "$USBIPD" list 2>/dev/null | tr -d '\r' | awk '
        /^Connected:/ { on = 1; next }
        /^Persisted:/ { on = 0 }
        !on || $1 !~ /^[0-9]+-[0-9]+(\.[0-9]+)*$/ { next }
        {
            if (!match($0, /(Not shared|Shared|Attached) *$/)) next
            state = substr($0, RSTART); sub(/ +$/, "", state)
            name = substr($0, 1, RSTART - 1); sub(/^[^ ]+ +[^ ]+ +/, "", name); sub(/ +$/, "", name)
            id = tolower($2)
            if (id ~ /^(0403:(6001|6010|6011|6014|6015)|10c4:ea60|1a86:(7523|55d4)|067b:2303)$/ \
                || tolower(name) ~ /serial|uart|cp210|ch340|ch910|ft232|ftdi|prolific/)
                print $1 "|" id "|" name "|" state
        }'
}

# attach_serial : on WSL, attach the USB serial adapter to Linux, after asking
attach_serial() {
    local candidates choice busid id name state number
    USBIPD=$(find_windows_tool usbipd.exe "/mnt/c/Program Files/usbipd-win/usbipd.exe")
    PWSH=$(find_windows_tool powershell.exe /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)
    if [ -z "$USBIPD" ] || [ -z "$PWSH" ]; then
        warn "usbipd is not installed on Windows."
        return 1
    fi
    mapfile -t candidates < <(serial_candidates)
    if [ ${#candidates[@]} -eq 0 ]; then
        warn "usbipd lists no USB serial adapter. Is the cable plugged in?"
        return 1
    fi
    choice="${candidates[0]}"
    if [ ${#candidates[@]} -gt 1 ]; then
        echo "More than one USB serial adapter:"
        for number in "${!candidates[@]}"; do
            IFS='|' read -r busid id name state <<<"${candidates[$number]}"
            echo "  $((number + 1))) $name ($id), BUSID $busid, $state"
        done
        read -r -p "Which one is the cable connected to the board? " number || return 1
        [[ "$number" =~ ^[0-9]+$ ]] && [ "$number" -ge 1 ] && [ "$number" -le ${#candidates[@]} ] || return 1
        choice="${candidates[$((number - 1))]}"
    fi
    IFS='|' read -r busid id name state <<<"$choice"
    echo "Found: $name ($id), BUSID $busid, $state."
    confirm "Attach it to Linux? Be sure it is the cable going to the board." || return 1
    if [ "$state" = "Not shared" ]; then
        echo "Windows asks for administrator permission, once, to share the adapter."
        "$PWSH" -NoProfile -Command "Start-Process -FilePath '$(wslpath -w "$USBIPD")' -ArgumentList 'bind','--busid','$busid' -Verb RunAs -Wait" \
            || true
    fi
    if [ "$state" != "Attached" ]; then
        "$USBIPD" attach --wsl --busid "$busid" || return 1
    fi
    for _ in $(seq 1 15); do
        [ -n "$(serial_ports)" ] && return 0
        sleep 1
    done
    warn "The adapter is attached but Linux shows no serial port."
    return 1
}

# ensure_serial : set SERIAL_DEVICE, helping to attach the adapter on WSL
ensure_serial() {
    local ports
    while [ -z "$SERIAL_DEVICE" ]; do
        mapfile -t ports < <(serial_ports)
        if [ ${#ports[@]} -eq 1 ]; then
            SERIAL_DEVICE="${ports[0]}"
        elif [ ${#ports[@]} -gt 1 ]; then
            echo "More than one serial port: ${ports[*]}"
            read -r -p "Which one is connected to the board? " SERIAL_DEVICE || exit 1
        else
            warn "No serial port found. Plug the USB-to-serial cable into the PC."
            if is_wsl; then
                attach_serial && continue
                wsl_serial_help
            fi
            pause "Ready?"
        fi
    done
    [ -e "$SERIAL_DEVICE" ] || die "Serial device not found: $SERIAL_DEVICE"
    ok "Serial port: $SERIAL_DEVICE"
}

flash_bootloader() {
    cat <<EOF

${BOLD}Prepare the hardware with the board NOT powered:${RESET}

  1. Mount the Astrial H15 module on the carrier.
  2. Connect the serial cable to the 40-pin header. It must be 3V3, never 5V.
         cable GND  ->  pin 6
         cable TX   ->  pin 29
         cable RX   ->  pin 7
  3. Set the carrier GPIO voltage to 1.8V.
  4. Select boot from UART, in one of these two ways:
         DIP switches: switch 1 ON, switch 2 OFF
         or fit the RPi boot jumper (nRPIBOOT) of the carrier

EOF
    pause "Done?"

    ensure_serial

    if command -v fuser >/dev/null && fuser "$SERIAL_DEVICE" >/dev/null 2>&1; then
        die "$SERIAL_DEVICE is in use. Close the program that holds it (picocom, minicom...) and run again."
    fi

    if [ "$(installed_version)" != "$TOOLS_VERSION" ]; then
        echo "A version warning for board tools $(installed_version) may follow: any $TOOLS_LINE.x is fine."
    fi
    # The loader needs sudo for the serial port: ask for the password now, not when the board is on.
    echo "The flashing tool needs administrator rights for the serial port."
    sudo -v
    pause "Power on the board now."

    # program_spi_flash.sh uses the python3 it finds first in PATH.
    export PATH="$VENV/bin:$PATH"

    until (cd "$RELEASE_DIR" && bash ./program_spi_flash.sh "$SERIAL_DEVICE"); do
        cat <<EOF

${RED}Flashing failed.${RESET} Check these, in order:
  - boot from UART: DIP switch 1 ON and 2 OFF, or RPi boot jumper fitted
  - TX and RX: cable TX on pin 29, cable RX on pin 7
  - serial port $SERIAL_DEVICE still present, and no other program using it

Switches and jumper are read at power-on only: ${BOLD}power the board off and on again${RESET}.

EOF
        confirm "Try again?" || exit 1
    done
    ok "Bootloader written"
}

if [ "$PREPARE_ONLY" = "1" ]; then
    ok "The host is ready."
    resume_hint
    exit 0
fi

echo "The host is ready. Flashing needs the board, a 3V3 USB-to-serial cable and a few minutes."
if confirm "Flash the bootloader now, with guidance?"; then
    flash_bootloader
else
    echo "Bootloader skipped."
fi

# ---------------------------------------------------------------------------
step "5/5  Install the operating system"

wic=$(ls "$RELEASE_DIR"/core-image-hailo-dev-astrial-h15*.wic 2>/dev/null | head -1 || true)
swu=$(ls "$RELEASE_DIR"/hailo-update-image-astrial-h15*.swu 2>/dev/null | head -1 || true)

normal_boot_text() {
    cat <<EOF

${BOLD}Back to normal boot, board NOT powered:${RESET}
  - DIP switches 1 OFF and 2 OFF, or the RPi boot jumper removed
  - carrier GPIO voltage (IO VREF) back to 3V3: peripherals may misbehave at 1.8V
EOF
}

# tftp_windows : the Windows side of the TFTP install: server, address and firewall
tftp_windows() {
    local pwsh local_app run_dir bin_dir script file dir tftpy_dir
    pwsh=$(find_windows_tool powershell.exe /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)
    [ -n "$pwsh" ] || { warn "PowerShell was not found."; return 1; }

    # A server left running by a previous run: it wrote "ready" and has not written "stopped".
    # (The command line of an elevated process cannot be read from here, so the files tell.)
    local_app=$("$pwsh" -NoProfile -Command '$env:LOCALAPPDATA' | tr -d '\r')
    run_dir="$(wslpath -u "$local_app")/Astrial/run"
    if [ -e "$run_dir/ready" ] && [ ! -e "$run_dir/stopped" ] \
        && [ -n "$("$pwsh" -NoProfile -Command 'Get-NetUDPEndpoint -LocalPort 69 -ErrorAction SilentlyContinue | Select-Object -First 1 | ForEach-Object { "busy" }' | tr -d '\r')" ]; then
        local answer
        ok "The TFTP server of this installer is already running."
        read -r -p "     Press Enter to use it, or type r to stop it and start it again: " answer || answer=""
        if [[ ! "$answer" =~ ^[Rr]$ ]]; then return 0; fi
        stop_tftp_windows
    fi

    bin_dir="$(wslpath -u "$local_app")/Astrial/bin"
    mkdir -p "$bin_dir"
    for script in astrial_h15_tftp_windows.ps1 tftp_server_windows.py; do
        file=""
        for dir in "$RELEASE_DIR" "$SCRIPT_DIR"; do
            [ -f "$dir/$script" ] && { file="$dir/$script"; break; }
        done
        [ -n "$file" ] || { warn "$script not found next to the release or the installer."; return 1; }
        cp "$file" "$bin_dir/$script"
    done
    "$VENV/bin/python3" -c 'import tftpy' 2>/dev/null || "$VENV/bin/pip" install --quiet tftpy
    tftpy_dir=$("$VENV/bin/python3" -c 'import os, tftpy; print(os.path.dirname(tftpy.__file__))')

    local args=(-Wic "$(wslpath -w "$wic")" -ServerScript "$local_app\\Astrial\\bin\\tftp_server_windows.py"
                -TftpyDir "$(wslpath -w "$tftpy_dir")")
    [ -z "$swu" ] || args+=(-Swu "$(wslpath -w "$swu")")
    "$pwsh" -NoProfile -ExecutionPolicy Bypass -File "$local_app\\Astrial\\bin\\astrial_h15_tftp_windows.ps1" "${args[@]}"
}

stop_tftp_windows() {
    local pwsh local_app run_dir
    pwsh=$(find_windows_tool powershell.exe /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)
    local_app=$("$pwsh" -NoProfile -Command '$env:LOCALAPPDATA' | tr -d '\r')
    run_dir="$(wslpath -u "$local_app")/Astrial/run"
    rm -f "$run_dir/stopped"
    : > "$run_dir/stop"
    for _ in $(seq 1 30); do
        [ -e "$run_dir/stopped" ] && { ok "TFTP server stopped, the network settings are restored."; return 0; }
        sleep 1
    done
    warn "The server did not confirm. Close its window; run the PowerShell script with -Cleanup if settings remain."
}

install_over_ethernet() {
    if ! is_wsl; then
        cat <<EOF

On Ubuntu, give the PC the address 10.0.0.2/24 on the Ethernet port connected to
the board, then, from the release folder:

    cd $RELEASE_DIR
    source $VENV/bin/activate
    sudo \$(which python3) tftp_server.py --port 69 .

The file the board asks for is named core-image-hailo-dev-astrial-h15.wic, without
the version: copy or link the image under that name in the same folder.
Then follow the steps of the README: $REPO_URL#quickstart
EOF
        return 0
    fi

    cat <<EOF

${BOLD}Connect the Ethernet cable${RESET} between the PC and the carrier. On a PoE carrier the
cable also carries power: use only one power source. If the board does not get
the image, try a switch between the two: some PC network cards do not talk to
the board directly.

The Windows side is prepared now: the TFTP server, the PC address 10.0.0.2 and a
firewall rule. Windows asks for permission once. Everything is undone when the
server is stopped.
EOF
    pause "Ready?"
    tftp_windows || { warn "The TFTP server did not start. Use a microSD card instead (option 2)."; return 1; }
    normal_boot_text
    ensure_serial
    local console="picocom --baud 115200 $SERIAL_DEVICE"
    [ -w "$SERIAL_DEVICE" ] || console="sudo $console"
    cat <<EOF

${BOLD}Open the serial console in a second terminal${RESET} (a new Ubuntu window), because the
U-Boot menu redraws the screen:

    $console

Then power the board and, in the U-Boot menu, choose:
    Update eMMC (wic) from TFTP        (or: Update SDCARD (wic) from TFTP)
The image is several GB: allow about 20 minutes. When the menu comes back the
image is written. Leave the UART console free in that terminal (picocom: Ctrl+A,
then Ctrl+X), then come back here.

EOF
    if confirm "Is the image written? Stop the TFTP server and restore the network settings?"; then
        stop_tftp_windows
    else
        echo "The server keeps running in its window. Close the window with Ctrl+C to stop it."
    fi
}

install_with_sd() {
    normal_boot_text
    cat <<EOF

Write this file to the microSD card with an image writer:

    $wic
EOF
    if is_wsl; then
        echo
        echo "Seen from Windows, for an image writer such as balenaEtcher:"
        echo "    $(wslpath -w "$wic")"
    fi
    cat <<EOF

On Linux with a card reader (check the device twice: dd writes wherever you point it):

    sudo dd if=$wic of=/dev/sdX bs=4M status=progress conv=fsync

Insert the card in the carrier, and in the U-Boot menu choose Boot from SD Card.
EOF
}

if [ -z "$wic" ]; then
    warn "No .wic image in $RELEASE_DIR."
else
    cat <<EOF
The board has no operating system until the image is written.

  1) Over Ethernet (TFTP), to the eMMC or a microSD card
  2) With a microSD card and a card reader
  3) Later
EOF
    read -r -p "Choice [1]: " choice || choice=3
    case "${choice:-1}" in
        1) install_over_ethernet ;;
        2) install_with_sd ;;
        *) echo "Run the script again when you want to install the operating system." ;;
    esac
fi

# ---------------------------------------------------------------------------
step "First boot"
cat <<EOF
Power the board, pick Boot from eMMC (or Boot from SD Card) in the U-Boot menu and
log in with user root, password root. A quick check: hailortcli scan

More in the README: $REPO_URL#4-when-the-script-ends
EOF
