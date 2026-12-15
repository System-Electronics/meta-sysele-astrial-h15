# Astrial H15 Board User Guide

## System Electronics Hailo-15 Development Platform

- [Quickstart](#quickstart) - from a new module to a login prompt
- [About this layer](#about-this-layer) - what it is, what it depends on, how it is versioned
- [Building the layer](#building-the-layer) - KAS and the manual route
- [Full board guide](docs/board-guide.md) - hardware, programming, first boot, troubleshooting

---

## Quickstart

From a new module to a Linux login prompt. You do not need to build anything: building the BSP and
writing applications are covered in [About this layer](#about-this-layer) and
[Building the layer](#building-the-layer).

A script does almost everything for you. It prepares your PC, then guides you step by step through
writing the bootloader and the operating system. What it cannot do is the cabling and the switches
on the board: they are shown below.

### What you need

- Astrial H15 module and a CM4/CM5 compatible carrier board
- a PC with Ubuntu 22.04 or newer, native or in WSL on Windows
- a USB-to-serial cable with **3V3 signalling, never 5V**
- an Ethernet cable, or a microSD card and reader

### 1. Download the installer into your Downloads folder

Download `astrial_h15_first_flash.sh` from the
[latest release](https://github.com/System-Electronics/meta-sysele-astrial-h15/releases/latest) and leave it in
your **Downloads** folder (on WSL the Windows Downloads folder is fine). That is the only file you need: the
script fetches the images and the flashing tools, which our release includes.

### 2. Start the script

Open an Ubuntu terminal (on Windows, open Ubuntu from the Start menu) as your normal user and run
**one** of these two commands:

```bash
bash /mnt/c/Users/*/Downloads/astrial_h15_first_flash.sh
```

on Windows with WSL, or `bash ~/Downloads/astrial_h15_first_flash.sh` on native Ubuntu. If you prefer not to
download the script with a browser:

```bash
mkdir -p ~/astrial && cd ~/astrial
curl -fLO https://github.com/System-Electronics/meta-sysele-astrial-h15/releases/latest/download/astrial_h15_first_flash.sh
bash astrial_h15_first_flash.sh
```

Always start it with `bash`: the downloaded file is not marked as executable.

### 3. What to expect from the script

It asks before it does anything that matters, and you can stop at any point with `Ctrl+C` or by
answering no. Run it again and it finds what is already done and asks whether to use it or to do it
again.

1. **The PC.** It installs the missing system packages (it asks for your sudo password), asks which
   release you want (Enter takes the latest), downloads it and prepares a Python environment with the
   flashing tool. If something is missing it says what and where to get it.
2. **The bootloader.** It asks whether to flash now, and shows what to prepare on the board. Do it with
   the board **not powered**:

   - connect the USB-to-serial cable to the 40-pin header: GND to pin 6, TX to pin 29, RX to pin 7;
   - set the carrier GPIO voltage to **1.8V**;
   - select boot from UART with the DIP switches (**switch 1 ON, switch 2 OFF**), or with the RPi boot
     jumper (nRPIBOOT) fitted.

   ![Serial cable connection](docs/images/serial.png)
   ![1.8V GPIO Voltage](docs/images/1v8.jpg)
   ![DIP switches set to programming mode](docs/images/dipswitch1on.png)

   On WSL the script also attaches the USB serial adapter to Linux: it shows the adapter it found, asks
   you to confirm that it is the cable going to the board, and Windows asks for permission once. Then it
   asks for the sudo password and tells you when to power the board. Writing takes a few minutes and ends
   with `SPI Flash Programming Completed Successfully`.
3. **The operating system.** It asks how to write the image: over Ethernet (TFTP) or with a microSD card.
   First go back to normal boot, with the board **not powered**:

   - DIP switches **1 OFF and 2 OFF**, or the RPi boot jumper removed;
   - carrier GPIO voltage back to **3V3**.

   ![DIP switches set to normal boot](docs/images/dipswitch1off.png)

   For TFTP, connect the Ethernet cable between PC and carrier. On a PoE carrier the cable also carries
   power: use only one power source. On WSL the script prepares the Windows side by itself (a TFTP server,
   the PC address `10.0.0.2` and a temporary firewall rule): Windows asks for permission and everything is
   undone at the end. It then tells you to open the serial console in a second terminal, power the board
   and choose **Update eMMC (wic) from TFTP** in the U-Boot menu. Allow about 20 minutes for the image.
   When the menu comes back, leave the console free (picocom: `Ctrl+A`, then `Ctrl+X`) and answer the
   script, which stops the server and restores the network settings.

### 4. When the script ends

The board has its bootloader and its operating system. Power it, pick **Boot from eMMC** (or **Boot
from SD Card**) in the U-Boot menu and log in with user `root`, password `root`. To check that the Hailo
accelerator is there:

```bash
hailortcli scan
```

The serial console uses the same cable and pins as the flashing: `sudo picocom --baud 115200 /dev/ttyUSB0`.

To develop your own applications, install Hailo's **Vision Processor Software Package** for Hailo-15H from the
[Hailo Developer Zone](https://hailo.ai/developer-zone/software-downloads/) (free account). You do not need it
to flash the board.

If something does not work:

- U-Boot repeats `ARP Retry count exceeded` during the TFTP transfer: the PC network card does not talk
  to the board directly. Put a switch between the two.
- No serial port: on WSL the adapter must be attached to Linux, and no other program may hold the port.
- Flashing fails: switches and jumper are read at power-on only, so power the board off and on again.

### Without the script

To do the steps yourself, or if your setup does not fit the script, follow the
[Full board guide](docs/board-guide.md). To update a board that already runs Linux, see
[Updating a running board](docs/board-guide.md#updating-a-running-board).

---

## About this layer

`meta-sysele-bsp` is the System Electronics BSP layer for the **Astrial H15** System on Module. 
It sits on top of Hailo's layers and adds the Astrial machine, its device trees, the
U-Boot and kernel integration, the on-board tools in `/opt/sysele` and the example applications.

### Maintainer

System Electronics. Send patches as pull requests against the default branch, or by
email to Riccardo Fiocchi <hwele05@systemelectronics.com>. Every patch is reviewed before it is merged.

### Dependencies

| Layer | Provides what we append to |
|---|---|
| `core` (poky, `yocto-4.0.35`) | the base |
| `meta-hailo-bsp` | `linux-yocto-hailo`, `hailo-secureboot-assets`, `core-image-hailo-dev` |
| `meta-hailo-media-library` | `libmedialib`, `libgstmedialib`, `expected` |

Yocto release: **kirkstone**. Declared in `conf/layer.conf` through `LAYERSERIES_COMPAT` and
`LAYERDEPENDS`, so a build without those layers fails instead of silently ignoring our bbappends.

The Hailo side comes from the **Hailo Vision Processor Software Package 1.12.0**, which also pins
`meta-hailo` at `kirkstone_v5.3.0` and the kernel at 5.15.32.

### What is in here

| Directory | Contents |
|---|---|
| `conf/machine/` | the `astrial-h15` machine definition |
| `conf/layer.conf` | collection name, dependencies, Yocto compatibility, layer version |
| `kas/` | build configuration: machine, VPU base, cache, poky and meta-hailo pins |
| `recipes-bsp/u-boot/` | U-Boot board support and device tree, including the DDR configuration |
| `recipes-kernel/linux/` | kernel device tree and the patches applied on top of `linux-yocto-hailo` |
| `recipes-sysele/` | `sysele-tools` (the `/opt/sysele` toolbox) and the DSI example applications |
| `recipes-media-library/`, `recipes-gstreamer/` | camera and video pipeline integration |
| `recipes-core/`, `recipes-media-library/` | image and hostname customisations |
| `scripts/` | host-side flashing and TFTP helpers |
| `wic/` | SD card image layout |
| `docs/board-guide.md` | the full board bring-up guide |
| `docs/images/` | pictures used by the README and the guide |

### Branches and versions

Branches are named after the Yocto release they target, as is usual for BSP layers: the name of a
branch says which world it builds for, and stays true for as long as the branch lives.

The live line is `kirkstone`. When it moves on, to a newer Hailo stack or a newer Yocto release, the
line left behind stays as a maintenance branch named after what it carries, for example
`kirkstone-vpu-1.12`.

Releases are tagged `vMAJOR.MINOR.PATCH`:

- **major** is the platform line: kirkstone is 1, scarthgap will be 2. Moving Yocto release breaks
  compatibility for anyone building on top, so it is a major.
- **minor** is a substantial change on our side, which in practice means picking up a new Hailo
  Vision Processor package.
- **patch** is everything else.

A release candidate is `v1.2.0-rc1` and is published as a prerelease.

Automatic builds do **not** create tags. A push to the live branch rewrites a single `continuous`
prerelease, so there is always one stable link to the latest build and no tags pile up. A real
release is created by pushing a `v*` tag by hand.

The version that a board reports is the same tag: `sysele-info` prints it on the `BSP` line, and it
is the first thing to ask for in a support request.

### Licence

MIT, granted by System Electronics BU System Ceramics S.p.a. See `LICENSE`.

`scripts/hailo15_board_tools-*.whl` is Hailo's flashing tool, redistributed under its own MIT licence
(`scripts/hailo15_board_tools_LICENSE.txt`).


## Building the layer

### Building with KAS

1. **Install KAS Build Tool**

```bash
pip3 install "kas==5.3"
```

2. **Clone Main Hailo Repository**

```bash
git clone --branch 1.12.0 --single-branch https://github.com/hailo-ai/meta-hailo-soc.git
cd meta-hailo-soc
```

3. **Clone System Electronics Customization Layer**

```bash
git clone https://github.com/System-Electronics-Org/meta-sysele-astrial-h15.git meta-sysele-bsp
```

4. **Secure Boot Configuration**

The Yocto build requires cryptographic keys for secure boot functionality. Create the customer keypair file:

```bash
# Navigate to the meta layer
cd meta-sysele-bsp
```

**Note**: The `customer_keypair.pem` file is intentionally not included in the repository for security reasons. 

For detailed instructions on generating and configuring secure boot keys, please refer to the **Hailo OS Secure Boot User Guide (hailo_os_secure_boot_user_guide.pdf)** available in the [Hailo Developer Zone](https://hailo.ai/developer-zone/software-downloads/).

**Warning**: Never commit private keys to version control. Keep your cryptographic keys secure and separate from your source code.

5. **Build Using KAS**

```bash
kas build meta-sysele-bsp/kas/astrial-h15.yml
```

This single command will:
- Initialize all required repositories and submodules
- Configure the build environment for Astrial H15
- Set up all necessary layers and dependencies
- Build the complete development image

### Alternative: manual build environment

If you prefer to set up the environment manually without KAS:

1. **Initialize Submodules**

```bash
git submodule update --init --recursive
```

2. **Initialize Build Environment**

```bash
source oe-init-build-env build-astrial-h15
```

3. **Configure Build Settings**

Edit `conf/local.conf`:
```bash
MACHINE = "astrial-h15"
DISTRO = "hailo-distro"
```

---

---

## Full board guide

The step-by-step procedure, with the parts the quickstart summarises: hardware details, the board
tools, TFTP and eMMC programming, validation and troubleshooting.

**[docs/board-guide.md](docs/board-guide.md)**
