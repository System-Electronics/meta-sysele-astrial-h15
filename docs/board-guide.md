# Astrial H15 Board Guide

The full procedure for bringing up an Astrial H15 board: hardware, environment, programming, first
boot and troubleshooting.

For what this layer is, how it is built and how it is versioned, see the
[README](../README.md). For the short path from a downloaded release to a login prompt, see
[Quickstart](../README.md#quickstart).

## Contents

1. [Introduction](#introduction)
2. [Hardware Overview](#hardware-overview)
3. [Prerequisites](#prerequisites)
4. [Development Environment Setup](#development-environment-setup)
5. [Board Configuration](#board-configuration)
6. [Initial Board Programming](#initial-board-programming)
7. [Operating System Installation](#operating-system-installation)
   - [Updating a running board](#updating-a-running-board)
8. [First Boot and Validation](#first-boot-and-validation)
9. [Troubleshooting](#troubleshooting)
10. [Support](#support)

---

## Introduction

The **Astrial H15** is a professional development board based on the Hailo-15 AI processor, customized by System Electronics for advanced edge AI applications. This guide provides step-by-step instructions to get your board operational from initial unboxing to running your first AI workloads.

### Key Features
- **Up to 20 TOPS AI processing** with Hailo-15 Vision Processor
- **Advanced camera capabilities** with integrated ISP supporting HDR, auto-focus, noise reduction
- **High-speed connectivity** including Gigabit Ethernet, USB 3.0, PCIe Gen3
- **Professional interfaces** with MIPI CSI/DSI for cameras and displays
- **Secure architecture** with hardware cryptography and secure boot
- **Yocto Linux-based OS** with Python 3.10 and AI development tools
- **Real-time, low-latency inference** optimized for edge computing
- **CM5 System on Module** form factor for industrial applications

---

## Hardware Overview

### Board Layout

![Astrial Overview](images/Astrial_website_scheda2-min.jpg)

### Key Components

1. **Hailo-15 Vision Processor** - Up to 20 TOPS AI processing power
2. **eMMC Storage** - 32GB onboard storage for applications and data
3. **Integrated Image Signal Processor (ISP)** - Advanced camera processing capabilities
4. **Gigabit Ethernet** - High-speed network connectivity
5. **MIPI CSI & DSI** - Camera and display interfaces
6. **USB 3.0 & PCIe Gen3** - High-bandwidth peripheral connectivity

### DIP Switch Configuration

The board features configuration DIP switches for different boot modes:

![DIP SWITCHES](images/dip_switches.png)

| Mode | Switch 1 | Switch 2 | Description |
|------|----------|----------|-------------|
| Normal Boot | OFF | OFF | Standard eMMC boot |
| SPI Programming | ON | OFF | Enable SPI flash programming |
| Recovery Mode | ON | ON | UART recovery mode |

---

## Prerequisites

### Hardware Requirements

- Host computer running Ubuntu 22.04 LTS or newer
- Minimum 8GB RAM, 100GB free disk space
- USB ports for serial connection
- Ethernet port or adapter
- Internet connection for package downloads

### Software Requirements

- Python 3.9 or newer
- Git version control system
- Build tools (will be installed during setup)

---

## Development Environment Setup

### Installing Hailo-15 Board Tools

The installer described in the [Quickstart](../README.md#quickstart) does the whole of this section for you.
To stop after the preparation, without flashing:

```bash
bash astrial-h15-first-flash.sh --prepare-only
```

To do it by hand:

**1. The release.** Download `astrial-h15-yocto-build-<version>.tar.gz` from the
[releases page](https://github.com/System-Electronics/meta-sysele-astrial-h15/releases). The archive has no
top-level directory: it unpacks into whatever directory you are in. Give it one of its own, one directory
per release:

```bash
mkdir -p ~/astrial/flashing/<version>/release
cd ~/astrial/flashing/<version>
tar -xzf ~/Downloads/astrial-h15-yocto-build-<version>.tar.gz -C release
```

```
~/astrial/flashing/
  hailo15_env_1.12/                             the Python environment below, shared by releases
  <version>/
    astrial-h15-yocto-build-<version>.tar.gz
    release/
      program_spi_flash.sh                      run the scripts from here
      hailo15_spi_flash_program
      uart_boot_fw_loader
      tftp_server.py
      core-image-hailo-dev-astrial-h15-<version>.wic
```

The scripts find the images relative to themselves, so **run them from inside `release/`**.

**2. The Hailo board tools.** The release archive includes the `hailo15_board_tools` Python package
(`hailo15_board_tools-<version>-py3-none-any.whl`, Hailo's MIT-licensed flashing tool), next to the scripts.
Create the environment **next to** the release directories, so it survives when you delete an old release:

```bash
sudo apt-get install python3-venv u-boot-tools picocom
cd ~/astrial/flashing
python3 -m venv hailo15_env_1.12
source hailo15_env_1.12/bin/activate
pip install ~/astrial/flashing/<version>/release/hailo15_board_tools-*-py3-none-any.whl tftpy
```

Releases older than the one that added the wheel do not include it: take it from Hailo's **Vision Processor**
Software Package 1.12.x for Hailo-15H ([Developer Zone](https://hailo.ai/developer-zone/software-downloads/),
not a package from the Accelerators section), in its `tools/` folder.

Activate it again in every new shell before running the scripts, which call the Hailo tools through
`sudo $(which python3)`:

```bash
source ~/astrial/flashing/hailo15_env_1.12/bin/activate
```

**3. Serial adapter.** On WSL the USB serial adapter has to be attached to Linux, from a Windows PowerShell,
or `/dev/ttyUSB0` never appears:

```powershell
usbipd list                          # find the BUSID of the serial adapter
usbipd bind --busid <BUSID>          # once only, as administrator
usbipd attach --wsl --busid <BUSID>  # every time the adapter is plugged in
```

Then continue with [Initial Board Programming](#initial-board-programming).

### Option 1: Using Prebuilt Images (Quick Start)

For rapid deployment without building from source, you can use the prebuilt images from the releases page of this repository:

**Download Prebuilt Images:**

Go to the [releases page](https://github.com/System-Electronics-Org/meta-sysele-astrial-h15/releases) and download the latest release artifact. The artifact is a zip file containing all the necessary files, including the `.wic` images.

**Available Images:**
- `core-image-hailo-dev-astrial-h15-<version>.wic` - Complete development image with AI tools

**Skip to [Operating System Installation](#operating-system-installation) if using prebuilt images.**

---

## Board Configuration

**Important**: The Astrial H15 is a System on Module (SoM) that requires a compatible carrier board. This guide uses the **Waveshare CM5 PoE Base-A** as reference, but the Astrial H15 is compatible with any CM4 or CM5 carrier board.

**Carrier Board Compatibility:**
- CM4 compatible carriers
- CM5 compatible carriers  
- Reference carrier: [Waveshare CM5 PoE Base-A](https://www.waveshare.com/cm5-poe-base-a.htm)

### Physical Setup

1. **Mount SoM on Carrier Board**

![Astrial H15 SoM mounted on Waveshare CM5 PoE carrier](images/waveshare_astrialh15.jfif)

Mount the Astrial H15 SoM onto your carrier board following the carrier manufacturer's installation guide.

2. **Connect Serial Debug Cable (FTDI)**

![FTDI cable connection to carrier board GPIO pins](images/serial.png)

Connect an FTDI USB-to-serial adapter with the following pin connections:

**FTDI to Carrier Board GPIO:**
- **GND (Black)** → **Pin 6** (Ground)
- **TX (Orange)** → **Pin 29** (GPIO5 - UART RX)  
- **RX (Yellow)** → **Pin 7** (GPIO4 - UART TX)

**Note**: Refer to your specific carrier board documentation for GPIO pinout confirmation. The pin numbers reference the standard 40-pin GPIO header layout.

**⚠️ Important GPIO Voltage Settings:**
- **MIPI/CSI Display**: When connecting displays to MIPI/CSI interfaces, the carrier board's **GPIO voltage must be set to 3.3V**

3. **Network Connection**

Connect an Ethernet cable between your host computer and the Ethernet port on your carrier board.

**For Waveshare CM5 PoE Base-A**: Use the onboard Gigabit Ethernet port or PoE functionality.

4. **Power Connection**

Connect power to your carrier board according to the carrier manufacturer's specifications.

**For Waveshare CM5 PoE Base-A**: Use either the DC power input or PoE power delivery.

### DIP Switch Configuration for Programming

Before initial programming, configure the DIP switches for SPI programming mode:

![DIP switches set to programming mode](images/dipswitch1on.png)

- Switch 1: **ON**
- Switch 2: **OFF**

Alternatively, fit the **RPi boot jumper** (nRPIBOOT) of the carrier: the board boots from UART with the
DIP switches left in normal position.

---

## Initial Board Programming

### Programming the SPI Flash

1. **Build the Yocto Image**

Using KAS (recommended):
```bash
kas build meta-sysele-bsp/kas/astrial-h15.yml
```

Or using manual bitbake:
```bash
bitbake core-image-hailo-dev
```

2. **Execute SPI Flash Programming**

The meta layer includes a pre-configured script for SPI flash programming. From your meta layer directory:

**Note**: with prebuilt images, run the script from the folder where the release was extracted
(`~/astrial/flashing/<version>/release` if you used the installer), with the Python environment active:

```bash
source ~/astrial/flashing/hailo15_env_1.12/bin/activate
./program_spi_flash.sh
```

When building from source, from your meta layer directory:

```bash
./scripts/program_spi_flash.sh
```

**Note**: this script will search the bootloader and all the other build files in the same folder or in a possible yocto build folder

**Optional**: If your serial device is not `/dev/ttyUSB0`, specify it as an argument:


```bash
./program_spi_flash.sh /dev/ttyUSB1
```


The script will automatically:
- Verify build artifacts are available
- Check serial device connectivity  
- Load UART boot firmware
- Program all required components to SPI flash
- Provide success confirmation and next steps

3. **Restore Normal Boot Configuration**

After successful programming, power down the board and restore DIP switches:

![DIP switches set to programming mode](images/dipswitch1off.png)

- Switch 1: **OFF**
- Switch 2: **OFF**

If you used the RPi boot jumper, remove it.

---

## Operating System Installation

### Setting Up TFTP Server

> **PoE carriers:** the Ethernet cable also carries power. Power the board from PoE alone, or disable PoE on
> the carrier and keep its own supply. Do not leave both.
>
> **Direct cable:** if U-Boot repeats `ARP Retry count exceeded`, the PC network card does not talk to the board
> directly. Put a switch between the two.
>
> **WSL:** the board cannot reach a server inside WSL, so the server runs on Windows. The installer prepares it
> (`astrial_h15_tftp_windows.ps1` and `tftp_server_windows.py` in the release): a TFTP server, the address
> `10.0.0.2` and a temporary firewall rule, all removed when the server stops. The board asks for the image under
> the name `core-image-hailo-dev-astrial-h15.wic`, without the version.

1. **Install TFTP Server Tools**

```bash
source ~/astrial/flashing/hailo15_env_1.12/bin/activate
pip install tftpy   # already there if you used the installer
```

2. **Start TFTP Server**

#### Option A: Using Prebuilt Images

Serve directly from the folder where the release was extracted:

```bash
cd ~/astrial/flashing/<version>/release
sudo $(which python3) ./tftp_server.py --port 69 .
```

With WSL, run the TFTP server on Windows: the board cannot reach a server inside WSL.

**Note**: Be sure that the folder contains the .wic file of the release

#### Option B: Using Built Images

The meta layer includes a pre-configured TFTP server script. From your meta layer directory:

```bash
cd meta-sysele-bsp/scripts
sudo $(which python3) ./tftp_server.py --port 69
```

**Note**: Root privileges (sudo) are required for binding to TFTP port 69.

The script will automatically:
- Detect the correct build directory path
- List available .wic files for programming
- Create symlinks for correct TFTP filename matching (`core-image-hailo-dev-astrial-h15.wic`)
- Configure network settings for board communication
- Provide clear status information

**Optional**: If your build directory is in a non-standard location, specify it manually:

```bash
sudo $(which python3) scripts/tftp_server.py --port 69 /custom/path/to/build/tmp/deploy/images/astrial-h15
```

### Programming eMMC Storage

1. **Configure Network Settings**

Set up your host computer with static IP:
- Host IP: `10.0.0.2`
- Board IP: `10.0.0.1` (automatically configured)

2. **Open Serial Terminal**

```bash
sudo picocom --baud 115200 /dev/ttyUSB0
```

**Note**: Root privileges may be required for serial port access depending on your system configuration.

3. **Power On and Access Boot Menu**

Power on the board. You should see the U-Boot boot menu:

The menu lists the ways to boot and the ways to write the storage. The ones that write are:

```
   Update eMMC (wic) from TFTP
   Update SDCARD (wic) from TFTP
```

Move with UP and DOWN, select with ENTER. Read the entry rather than counting positions: the menu
gains and loses entries between releases, so a position is not a stable way to refer to one.

4. **Configure Boot Environment** (Optional)

The board environment is pre-configured with correct values. However, if needed, you can manually set:

```bash
setenv boot_mmc 'run bootargs_base bootargs_mmc && run load_fitimage_from_mmc && bootm ${far_ram_addr}#conf-sysele_${machine_name}.dtb${dtb_overlays}'
setenv machine_name astrial-h15
setenv core_image_name core-image-hailo-dev
setenv board astrial-h15
saveenv
```

**Note**: These values are automatically configured in the meta layer and don't typically require manual setting.

5. **Program eMMC**

**IMPORTANT**: From the U-Boot menu, select **"Update eMMC (wic) from TFTP"**, by name.

The system will:
- Download `core-image-hailo-dev-astrial-h15.wic` via TFTP
- Write the complete image (kernel + rootfs) to eMMC storage
- Return to the boot menu

**Expected TFTP output:**
```
TFTP from server 10.0.0.2; our IP address is 10.0.0.1
Filename 'core-image-hailo-dev-astrial-h15.wic'
Load address: 0x85000000
Loading: ############### (several minutes for ~2GB transfer)
Bytes transferred = 2290767872 (888a5800 hex)
Device: sdio1@78001000
Manufacturer ID: 9e
OEM: 100
Name: IM032 
Bus Speed: 52000000
Mode: MMC High Speed (52MHz)
Rd Block Len: 512
MMC version 5.1
High Capacity: Yes
Capacity: 29.1 GiB
Bus Width: 4-bit
Erase Group Size: 512 KiB
HC WP Group Size: 8 MiB
User Capacity: 29.1 GiB
Boot Capacity: 4 MiB ENH
RPMB Capacity: 4 MiB ENH
Boot area 0 is not write protected
Boot area 1 is not write protected

MMC write: dev # 1, block # 0, count 4474157 ... 
(wait several minutes for eMMC programming to complete)
4474157 blocks written: OK
```

**IMPORTANT TIMING NOTES:**
- **TFTP Download**: Takes several minutes (~2-5 minutes for 2GB+ image transfer)
- **eMMC Programming**: After download completes, wait additional 3-5 minutes for the actual writing to eMMC
- **Do NOT interrupt**: The process may appear frozen during eMMC write - this is normal
- **Total time**: Allow 10-15 minutes total for the complete process

**Note**: If you see `Filename 'fitImage'` instead of the .wic file, you selected the wrong menu option. Use the `bootmenu` command to return to the menu and select "Update eMMC (wic) from TFTP".

---

## Updating a running board

SWUpdate updates a board that already runs Linux; it is not a way to install a blank one. Every
release ships a `.swu`. Serve it with the TFTP server above, under the name
`hailo-update-image-astrial-h15.swu`, and launch the update from the board:

```bash
/etc/run_swupdate.sh -b -s 10.0.0.2 -r hailo-update-image-astrial-h15.swu
```

The board records the request, reboots into `swupdate-image`, fetches the file, writes it to the eMMC
and comes back on the new system. Nothing needs to be typed at the console while it runs.
`swupdate-image` carries no SSH server, so for a few minutes the board answers ping but refuses port
22: that is the update working.

> **An update moves the boot source.** `spl_boot_source` goes from `nor` to `mmc21`, which moves
> U-Boot from the SPI-NOR to the eMMC boot partition. It happens on every update. Afterwards a
> corrupted eMMC leaves the board with no bootloader, where before it would still have come up from
> the SPI-NOR.

---

## First Boot and Validation

### Booting the Operating System

1. **Select eMMC Boot**

From the U-Boot menu, select "Boot from eMMC".

2. **First Boot Process**

The system will boot into the Yocto Linux environment. First boot may take several minutes.

3. **Login**

You should see the prompt: `root@astrialh15:~#`

Default credentials:
- Username: `root`
- Password: `root`

### System Validation

1. **Check System Information**

```bash
uname -a
cat /proc/cpuinfo
```

2. **Verify Hailo Driver**

```bash
lsmod | grep hailo
```

3. **Test Hailo Runtime**

```bash
hailortcli scan
```

4. **Verify Python3 and PyHailort**

```bash
python3 --version
python3 -c "import hailort; print('PyHailort available')"
python3 -c "import numpy; print('NumPy available')"
```

5. **Test Network Connectivity**

```bash
ping 8.8.8.8
```

6. **Check Storage**

```bash
df -h
```

---

## Troubleshooting

### Common Issues

#### Board Not Powering On

![Power LED indicators](images/powerled.png)

- Verify power adapter connection according to your carrier board specifications
- Check power LED indicators on the board
- Ensure your power supply meets the carrier board requirements

#### Serial Connection Issues

- Verify USB-to-serial driver installation
- Check device path (`/dev/ttyUSB0` or similar)
- Ensure correct baud rate (115200)
- **Troubleshooting**: If no serial output appears, try setting the carrier board's GPIO voltage to 1.8V

#### TFTP Transfer Failures

- Verify network connectivity between host and board
- Check firewall settings on host computer
- Ensure TFTP server is running with correct permissions

#### Process Appears Frozen During eMMC Programming

**Symptoms**: After TFTP download completes, the system shows `MMC write: dev # 1, block # 0, count XXXXX ...` and appears to hang.

**This is NORMAL behavior**: 
- The eMMC writing process takes 3-5 minutes and shows no progress indicators
- Do NOT power cycle or interrupt the board during this phase
- Wait patiently for the `blocks written: OK` message
- Total process time: 10-15 minutes from start to finish

#### System Shutdown Issues

**Note**: The `poweroff` command has been configured to properly power down the system. However, if you experience issues:

**Alternative shutdown methods**:
```bash
halt -p     # Force power off
shutdown -h now    # Standard shutdown
```

#### Wrong File Being Downloaded (fitImage instead of .wic)

If you see TFTP downloading `fitImage` instead of `core-image-hailo-dev-astrial-h15.wic`:

**Cause**: You selected the wrong boot menu option (likely "Boot from NFS" or "Autodetect")

**Solution**: 
1. Press Ctrl+C to interrupt the boot process
2. Run `bootmenu` command to return to the boot menu  
3. Select exactly **"Update eMMC (wic) from TFTP"**
4. Verify the TFTP output shows the .wic filename

#### Boot Menu Not Appearing

- Verify SPI flash programming was successful
- Check DIP switch configuration
- Power cycle the board

#### SPL Boot Error (Partition Not Valid)

If you see errors like "Partition 1 not valid" or "SPL: failed to boot from all boot devices", this indicates the boot source configuration needs to be updated.

**Solution**: The meta layer has been configured with the correct boot source (`nor` instead of `mmc2`) and improved autodetect logic. Rebuild and reprogram:

```bash
bitbake core-image-hailo-dev -c cleansstate
bitbake core-image-hailo-dev
./scripts/program_spi_flash.sh
```

#### Automatic Boot Sequence

The board's autodetect feature now follows this logical sequence:
1. **eMMC Boot** - Primary boot source (when programmed)
2. **SD Card Boot** - Automatic fallback when eMMC is empty/invalid
3. **NFS Boot** - Network boot fallback
4. **Error** - If all sources fail

This ensures that boards with empty eMMC will automatically boot from SD card without manual menu selection.

### Getting Help

For technical support:

1. Check the troubleshooting section above
2. Review system logs: `dmesg` and `/var/log/messages`
3. Open an issue on the official GitHub repository with:
   - Board serial number  
   - Detailed error description
   - System logs if applicable

---

## Support

### Technical Support

**System Electronics**
- **GitHub Issues**: [https://github.com/System-Electronics-Org/meta-sysele-astrial-h15/issues](https://github.com/System-Electronics-Org/meta-sysele-astrial-h15/issues)
- **Website**: [https://www.systemelectronics.ai/en](https://www.systemelectronics.ai/en)

### Documentation Updates

This documentation is regularly updated. Check the GitHub repository for the latest version.

### Community Resources

- **Main Repository**: [https://github.com/System-Electronics-Org/meta-sysele-astrial-h15](https://github.com/System-Electronics-Org/meta-sysele-astrial-h15)
- **Prebuilt Images**: [https://github.com/System-Electronics-Org/meta-sysele-astrial-h15/releases](https://github.com/System-Electronics-Org/meta-sysele-astrial-h15/releases)

---

*Copyright © 2025-2026 System Electronics BU System Ceramics S.p.a.*
*System Electronics, a Coesia brand.*
*Released under the MIT License, see [LICENSE](../LICENSE).*

*The Hailo software this layer builds against is covered by its own licence terms, which are not
affected by the above.*

