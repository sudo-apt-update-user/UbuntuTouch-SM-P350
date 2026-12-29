# Ubuntu Touch 24.04 LTS (Mainline Linux arm64) for Samsung Galaxy Tab A 8.0 with S Pen (`SM-P350` / `gt5note8wifi`)

Native 64-bit (`arm64`) **Mainline Linux + Ubuntu Touch 24.04 LTS (Lomiri + Mesa Freedreno Wayland)** port for the **Samsung Galaxy Tab A 8.0 (2015) with S Pen, Wi-Fi (`SM-P350`, Qualcomm Snapdragon 410 `APQ8016`, 2 GB RAM, 16 GB eMMC)** — booting directly via `lk2nd` with **zero Halium / libhybris / Android 3.10 kernel**.

## Hardware Target
- **Model:** Samsung Galaxy Tab A 8.0 (2015) with S Pen, Wi-Fi (`SM-P350` / `gt5note8wifi`)
- **SoC:** Qualcomm APQ8016 (Snapdragon 410, 4× Cortex-A53 `aarch64`, Adreno 306 GPU)
- **RAM / Storage:** 2 GB RAM, 16 GB internal eMMC (eMMC-only target, no microSD required)
- **Display:** 8.0" `768×1024` PLS LCD (Samsung S6D7AA0 MIPI DSI)
- **Bootloader:** `lk2nd` (installed in `recovery` during bring-up; stock Android `boot` untouched until desktop is verified)
- **Mainline Base:** `msm8916-mainline/linux` (`msm8916-samsung-gt58.dtb` + `SM-P350` S Pen extensions)

## Bring-Up Milestones
1. **Stage 1 (Kernel & Hardware Bring-Up):** 64-bit `msm8916-mainline` kernel + `msm8916-samsung-gt58.dtb` + USB gadget (`RNDIS` / `NCM` SSH on `172.16.42.1`) + framebuffer console (`fastboot boot prebuilt/boot-bringup-sm-p350.img`).
2. **Stage 2 (Ubuntu Touch 24.04 LTS Rootfs):** `arm64` Ubuntu 24.04 (`noble`) + UBports Lomiri + Mesa Freedreno Wayland image for `userdata` (`ext4`), with first-boot runtime extraction of Wi-Fi/Bluetooth/Audio/GPU firmware from the tablet's own `modem`/`firmware` partition (no proprietary blobs redistributed in this repository).
3. **Stage 3 (SM-P350 Polish):** Lomiri `768×1024` scaling, Wi-Fi/BT/audio verification, accelerometer rotation, charging quirks, and Wacom S Pen DTS enablement.

## Safety Rules
- Never touch `sbl1`, `aboot`, `tz`, `rpm`, `hyp`, `efs`, or GPT boundaries.
- Keep `lk2nd` in `recovery` and test kernels safely via `sudo fastboot boot` before permanently flashing `boot`.
- Never redistribute proprietary Qualcomm/Samsung firmware binaries in this repository.
