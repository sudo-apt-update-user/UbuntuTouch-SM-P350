#!/bin/sh
# First-boot runtime firmware extractor for Samsung SM-P350 (APQ8016)
# Copies Qualcomm WCNSS/Modem/DSP firmware directly from the device's own
# read-only eMMC firmware partition (apnhlos/modem) into /lib/firmware.
# No proprietary vendor firmware is distributed in this repository.
set -eu

STAMP=/var/lib/sm-p350-firmware-extracted
[ -f "$STAMP" ] && exit 0

FW_MNT=/mnt/firmware
mkdir -p "$FW_MNT" /lib/firmware/qcom /lib/firmware/wlan/prima

find_fw_part() {
    for target in apnhlos modem; do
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

MOUNTED_BY_US=0
if ! mountpoint -q "$FW_MNT" 2>/dev/null; then
    FWDEV=$(find_fw_part || true)
    if [ -n "${FWDEV:-}" ] && [ -b "$FWDEV" ]; then
        if mount -t vfat -o ro "$FWDEV" "$FW_MNT" 2>/dev/null; then
            MOUNTED_BY_US=1
        fi
    fi
fi

if mountpoint -q "$FW_MNT" 2>/dev/null; then
    IMG_DIR="$FW_MNT/image"
    [ -d "$IMG_DIR" ] || IMG_DIR="$FW_MNT"
    for f in "$IMG_DIR"/*; do
        [ -f "$f" ] || continue
        base=$(basename "$f")
        case "$base" in
            wcnss.*|mba.*|modem.*|venus.*|a300_*|adsp.*|cmnlib.*|qseecom.*)
                cp -n "$f" "/lib/firmware/$base" 2>/dev/null || true
                cp -n "$f" "/lib/firmware/qcom/$base" 2>/dev/null || true
                ;;
            WCNSS_qcom_wlan_nv.bin)
                cp -n "$f" "/lib/firmware/wlan/prima/$base" 2>/dev/null || true
                ;;
        esac
    done
    touch "$STAMP"
    [ "$MOUNTED_BY_US" = "1" ] && umount "$FW_MNT" 2>/dev/null || true
    # Reload Wi-Fi / remoteproc drivers now that firmware is available
    modprobe -r wcn36xx qcom_wcnss_pil 2>/dev/null || true
    modprobe qcom_wcnss_pil 2>/dev/null || true
    modprobe wcn36xx 2>/dev/null || true
fi
exit 0
