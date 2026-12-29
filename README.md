# Ubuntu Touch 24.04-2.x LTS (Mainline Linux arm64) for Samsung Galaxy Tab A 8.0 with S Pen (`SM-P350` / `gt5note8wifi`)

Native 64-bit (`arm64`) **Mainline Linux 6.12.1 + Ubuntu Touch 24.04-2.x LTS (Lomiri + Mesa Freedreno Wayland)** port for the **Samsung Galaxy Tab A 8.0 (2015) with S Pen, Wi-Fi (`SM-P350`, Qualcomm Snapdragon 410 `APQ8016`, 2 GB RAM, 16 GB eMMC)** — booting directly via `lk2nd` with **zero Halium / libhybris / Android 3.10 kernel**.

## Hardware Target & Verified Bring-Up Status
- **Model:** Samsung Galaxy Tab A 8.0 (2015) with S Pen, Wi-Fi (`SM-P350` / `gt5note8wifi`)
- **SoC:** Qualcomm APQ8016 (Snapdragon 410, 4× Cortex-A53 `aarch64`, Adreno 306 GPU)
- **RAM / Storage:** 2 GB RAM, 16 GB internal eMMC (eMMC-only target, no microSD required)
- **Display:** 8.0" `768×1024` PLS LCD (Samsung S6D7AA0 MIPI DSI) — **verified live on SM-P350 hardware**
- **I2C Peripherals Probed Live on Linux 6.12.1:**
  - `0-0034`: `tfa9895` speaker amplifier
  - `1-0010`: `cm3323` ambient light sensor
  - `1-001d`: `lis2hh12` accelerometer
  - `2-0036`: `max77849-battery` fuel gauge
  - `3-0020`: `bt532` Zinitix capacitive touchscreen
- **eMMC Layout Verified Live:** `apnhlos` (`mmcblk0p1`, 150 Qualcomm firmware files in `/image/`), `system` (`mmcblk0p25`), `cache` (`mmcblk0p26`), `userdata` (`mmcblk0p28`, ~11.7 GiB)
- **USB Gadget Networking Verified Live:** ConfigFS RNDIS `usb0 = 172.16.42.1/24`
- **Bootloader:** `lk2nd` kept in `recovery`; stock Android `boot` stays untouched during testing (`fastboot boot`)

## Flash & Boot (Ubuntu Host PC — No Docker / No Kernel Compile Needed)

Clone the repository on your Ubuntu PC, build the sparse `userdata` image natively (~4–5 min using the prebuilt mainline `6.12.1` kernel & modules), put the tablet into **`lk2nd` Fastboot**, and flash:

```bash
git clone https://github.com/sudo-apt-update-user/UbuntuTouch-SM-P350.git
cd UbuntuTouch-SM-P350

# 1. Build out/ubuntu-touch-24.04-sm-p350-userdata.simg natively on Ubuntu
sudo ./scripts/build_rootfs_local_ubuntu.sh

# 2. Flash Ubuntu Touch 24.04-2.x Mainline rootfs to userdata (mmcblk0p28)
sudo fastboot flash userdata out/ubuntu-touch-24.04-sm-p350-userdata.simg

# 3. Boot Mainline Linux 6.12.1 safely without touching Android boot partition
sudo fastboot boot prebuilt/boot-bringup-sm-p350.img
```

On first boot:
- `initramfs/init` detects the `ext4` Ubuntu Touch rootfs on `userdata` (`mmcblk0p28`), mounts `apnhlos` read-only at `/mnt/firmware`, and switches root into `systemd`.
- `sm-p350-resize-rootfs.service` automatically expands the filesystem to the full ~11.7 GiB `userdata` partition.
- `sm-p350-firmware.service` extracts Qualcomm WCNSS/Modem/DSP/NV firmware dynamically from the tablet's own read-only `apnhlos`/`persist`/`system` partitions into `/lib/firmware` (no proprietary blobs are distributed in this repo).
- `sm-p350-usb-net.service` brings up USB RNDIS (`172.16.42.1`) with SSH enabled:
  ```bash
  ssh phablet@172.16.42.1   # password: phablet
  ```

## Rebuilding From Source
1. **Kernel + DTB + Dual-Mode Initramfs (`prebuilt/boot-bringup-sm-p350.img`):**
   ```bash
   ./scripts/build_kernel.sh
   ```
2. **Ubuntu Touch 24.04-2.x Mainline Rootfs (`out/ubuntu-touch-24.04-sm-p350-userdata.simg.xz`):**
   Repacks the official UBports CI `ubports/24.04-2.x` mainline ARM64 image natively on `x86_64` Docker (`losetup` + `rsync -aHAX`), trims desktop/VM bloat, injects `6.12.1-msm8916` modules and SM-P350 overlay:
   ```bash
   ./scripts/repack_ut2404_mainline.sh
   ```

## Bring-Up Milestones
- [x] **Stage 1:** Mainline Linux 6.12.1 `arm64` kernel + S6D7AA0 display + eMMC + I2C + USB RNDIS verified on live `SM-P350` hardware
- [x] **Stage 2:** Ubuntu Touch 24.04-2.x Mainline (`arm64` Lomiri + Mesa Freedreno + `a300` GPU firmware + runtime firmware extractor + SSH) rootfs built & packaged (`v0.1-alpha`)
- [ ] **Stage 3:** Live Lomiri/GPU/Wi-Fi/BT/Audio/Touchscreen validation on `SM-P350` + Wacom S Pen DTS (`msm8916-samsung-gt5note8.dts`)

## Safety Rules
- Never touch `sbl1`, `aboot`, `tz`, `rpm`, `hyp`, `efs`, or GPT boundaries.
- Keep `lk2nd` in `recovery` and test kernels safely via `sudo fastboot boot` before permanently flashing `boot`.
- Never redistribute proprietary Qualcomm/Samsung firmware binaries in this repository.
