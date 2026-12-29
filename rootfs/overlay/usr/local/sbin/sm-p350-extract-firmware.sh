#!/bin/sh
# First-boot runtime firmware extractor for Samsung SM-P350 (APQ8016)
# Copies Qualcomm WCNSS/Modem/DSP/NV firmware directly from the device's own
# read-only eMMC partitions (apnhlos/modem, persist, system) into /lib/firmware.
# No proprietary vendor firmware is distributed in this repository.
set -eu

STAMP=/var/lib/sm-p350-firmware-extracted
[ -f "$STAMP" ] && exit 0

mkdir -p /mnt/fw_apn /mnt/fw_per /mnt/fw_sys \
         /lib/firmware/qcom /lib/firmware/qcom/venus-1.8 /lib/firmware/wlan/prima

find_part() {
    for target in "$@"; do
        for ue in /sys/block/mmcblk0/mmcblk0p*/uevent; do
            [ -f "$ue" ] || continue
            pname=$(grep '^PARTNAME=' "$ue" | cut -d= -f2)
            if [ "$pname" = "$target" ]; then
                dev=$(grep '^DEVNAME=' "$ue" | cut -d= -f2)
                echo "/dev/$dev"
                return 0
            fi
        done
    done
    return 1
}

copy_fw_dir() {
    src="$1"
    [ -d "$src" ] || return 0
    for f in "$src"/*; do
        [ -f "$f" ] || continue
        base=$(basename "$f")
        case "$base" in
            wcnss.*|mba.*|modem.*|adsp.*|cmnlib.*|qseecom.*)
                cp -n "$f" "/lib/firmware/$base" 2>/dev/null || true
                cp -n "$f" "/lib/firmware/qcom/$base" 2>/dev/null || true
                ;;
            venus.*)
                cp -n "$f" "/lib/firmware/qcom/venus-1.8/$base" 2>/dev/null || true
                cp -n "$f" "/lib/firmware/$base" 2>/dev/null || true
                ;;
            WCNSS_qcom_wlan_nv.bin)
                cp -n "$f" "/lib/firmware/wlan/prima/$base" 2>/dev/null || true
                ;;
        esac
    done
}

# 1. apnhlos / modem partition (FAT32): wcnss.*, mba.*, modem.*, venus.*
# First check /mnt/firmware (already mounted read-only by initramfs)
if [ -d /mnt/firmware/image ] || [ -d /mnt/firmware ]; then
    copy_fw_dir /mnt/firmware/image
    copy_fw_dir /mnt/firmware
fi
if [ ! -f /lib/firmware/wcnss.mdt ]; then
    APN_DEV=$(find_part apnhlos modem || true)
    if [ -n "${APN_DEV:-}" ] && [ -b "$APN_DEV" ]; then
        if mount -t vfat -o ro "$APN_DEV" /mnt/fw_apn 2>/dev/null; then
            copy_fw_dir /mnt/fw_apn/image
            copy_fw_dir /mnt/fw_apn
            umount /mnt/fw_apn 2>/dev/null || true
        fi
    fi
fi

# 2. persist partition (ext4): WCNSS_qcom_wlan_nv.bin
PER_DEV=$(find_part persist || true)
if [ -n "${PER_DEV:-}" ] && [ -b "$PER_DEV" ]; then
    if mount -t ext4 -o ro,noload "$PER_DEV" /mnt/fw_per 2>/dev/null; then
        copy_fw_dir /mnt/fw_per
        copy_fw_dir /mnt/fw_per/wlan/prima
        umount /mnt/fw_per 2>/dev/null || true
    fi
fi

# 3. stock Android system partition (ext4, read-only): fallback for WCNSS_qcom_wlan_nv.bin
if [ ! -f /lib/firmware/wlan/prima/WCNSS_qcom_wlan_nv.bin ]; then
    SYS_DEV=$(find_part system || true)
    if [ -n "${SYS_DEV:-}" ] && [ -b "$SYS_DEV" ]; then
        if mount -t ext4 -o ro,noload "$SYS_DEV" /mnt/fw_sys 2>/dev/null; then
            for d in /mnt/fw_sys/etc/firmware/wlan/prima /mnt/fw_sys/vendor/firmware/wlan/prima /mnt/fw_sys/etc/firmware; do
                copy_fw_dir "$d"
            done
            umount /mnt/fw_sys 2>/dev/null || true
        fi
    fi
fi

# Handle venus.mdt -> venus.mbn fallback if needed
if [ ! -f /lib/firmware/qcom/venus-1.8/venus.mbn ] && [ -f /lib/firmware/qcom/venus-1.8/venus.mdt ]; then
    ln -sf venus.mdt /lib/firmware/qcom/venus-1.8/venus.mbn 2>/dev/null || true
fi

rmdir /mnt/fw_apn /mnt/fw_per /mnt/fw_sys 2>/dev/null || true

if [ -f /lib/firmware/wcnss.mdt ]; then
    touch "$STAMP"
    modprobe -r wcn36xx btqcomsmd qcom_wcnss_pil 2>/dev/null || true
    modprobe qcom_wcnss_pil 2>/dev/null || true
    modprobe wcn36xx 2>/dev/null || true
    modprobe btqcomsmd 2>/dev/null || true
    modprobe qcom_q6v5_mss 2>/dev/null || true
fi
exit 0
