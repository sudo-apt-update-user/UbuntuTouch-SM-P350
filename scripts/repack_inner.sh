#!/usr/bin/env bash
# Runs inside native x86_64 ubuntu:24.04 privileged container to repack UBports
# 24.04-2.x Mainline ARM64 rootfs for Samsung SM-P350 (APQ8016).
# Copies directly from source ext4 loop mount -> target ext4 loop mount via
# rsync -aHAX --numeric-ids (preserves xattrs/caps/hardlinks, avoids overlayfs tar bugs).
set -euo pipefail

HOST_UID="${1:-1000}"
HOST_GID="${2:-1000}"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq xz-utils e2fsprogs parted kmod zstd openssl file rsync >/dev/null

WORK=/work/work/repack
RAW=/work/work/repack/pdk.raw
EXT4=/work/out/ubuntu-touch-24.04-sm-p350-userdata.ext4
SRC=/mnt/pdk_src
DST=/mnt/pdk_dst
LOOP_SRC=""
LOOP_DST=""

cleanup() {
    set +e
    umount "$SRC" 2>/dev/null || true
    umount "$DST" 2>/dev/null || true
    [ -n "$LOOP_SRC" ] && losetup -d "$LOOP_SRC" 2>/dev/null || true
    [ -n "$LOOP_DST" ] && losetup -d "$LOOP_DST" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

rm -rf "$WORK" "$EXT4"
mkdir -p "$WORK" "$SRC" "$DST"

echo "[repack] Decompressing ubuntu-touch-pdk-img-arm64.raw.xz..."
xz -dc /work/work/dl/ubuntu-touch-pdk-img-arm64.raw.xz > "$RAW"

echo "[repack] Locating ext4 rootfs partition in $RAW..."
read -r P3_OFF P3_SIZ < <(
    parted -ms "$RAW" unit B print \
    | awk -F: '$5 == "ext4" {gsub(/B/,"",$2); gsub(/B/,"",$4); print $2, $4; exit}'
)
if [ -z "${P3_OFF:-}" ] || [ -z "${P3_SIZ:-}" ]; then
    echo "ERROR: Could not locate ext4 partition in $RAW" >&2
    exit 1
fi
LOOP_SRC=$(losetup -f --show --offset "$P3_OFF" --sizelimit "$P3_SIZ" "$RAW")
mount -t ext4 -o ro "$LOOP_SRC" "$SRC"

echo "[repack] Inspecting UBports session/LightDM/deviceinfo/UFW configs..."
for f in /etc/lightdm/lightdm.conf.d/90-phablet.conf \
         /usr/share/lightdm/lightdm.conf.d/51-lomiri-greeter.conf \
         /usr/share/lightdm/lightdm.conf.d/52-ubuntu-touch.conf \
         /etc/ufw/ufw.conf \
         /etc/default/isc-dhcp-server; do
    if [ -f "$SRC$f" ]; then
        echo "--- $f ---"
        cat "$SRC$f"
    fi
done
ls -la "$SRC/etc/deviceinfo/" "$SRC/etc/deviceinfo/devices/" 2>/dev/null || true
if [ -f "$SRC/usr/bin/ubuntu-touch-session" ]; then
    echo "--- /usr/bin/ubuntu-touch-session (grep conf/device) ---"
    grep -nE "ubuntu-touch-session\.d|deviceinfo|FORM_FACTOR|android\.conf|generic\.conf" "$SRC/usr/bin/ubuntu-touch-session" || true
fi

echo "[repack] Creating target 7168 MiB ext4 filesystem..."
truncate -s 7168M "$EXT4"
mke2fs -t ext4 -L UBUNTU_TOUCH -b 4096 -i 8192 -O ^metadata_csum_seed,^orphan_file "$EXT4" >/dev/null
LOOP_DST=$(losetup -f --show "$EXT4")
mount -t ext4 -o rw,noatime "$LOOP_DST" "$DST"

echo "[repack] Syncing rootfs with rsync -aHAX (stripping VM kernels, non-qcom firmware, caches)..."
rsync -aHAX --numeric-ids \
    --exclude='/boot/vmlinuz*' \
    --exclude='/boot/initrd*' \
    --exclude='/boot/System.map*' \
    --exclude='/boot/config-*' \
    --exclude='/boot/grub*' \
    --exclude='/boot/efi*' \
    --exclude='/lib/modules/*' \
    --exclude='/usr/lib/modules/*' \
    --exclude='/usr/lib/firmware/*' \
    --exclude='/var/cache/apt/archives/*.deb' \
    --exclude='/var/lib/apt/lists/*' \
    --exclude='/usr/src/*' \
    --exclude='/tmp/*' \
    --exclude='/lost+found' \
    "$SRC/" "$DST/"

echo "[repack] Copying Adreno 306, Venus 1.8 & Wi-Fi regulatory.db firmware from linux-firmware..."
SRC_FW="$SRC/usr/lib/firmware"
[ ! -d "$SRC_FW" ] && SRC_FW="$SRC/lib/firmware"
DST_FW="$DST/usr/lib/firmware"
[ ! -d "$DST/usr/lib/firmware" ] && [ ! -L "$DST/lib" ] && DST_FW="$DST/lib/firmware"
mkdir -p "$DST_FW/qcom/venus-1.8" "$DST_FW/wlan/prima"
if [ -d "$SRC_FW" ]; then
    cp -a "$SRC_FW"/regulatory.db* "$DST_FW/" 2>/dev/null || true
    cp -a "$SRC_FW"/qcom/a300_* "$DST_FW/qcom/" 2>/dev/null || true
    cp -a "$SRC_FW"/qcom/venus-1.8/* "$DST_FW/qcom/venus-1.8/" 2>/dev/null || true
    cp -a "$SRC_FW"/qcom/NOTICE* "$DST_FW/qcom/" 2>/dev/null || true
    find "$DST_FW" -type f -name "*.zst" -exec zstd -dq --rm {} +
    echo "[repack] Kept firmware files:"
    find "$DST_FW" -maxdepth 3 -type f | sort
fi

# Release source image right away to reclaim 25 GB disk space
umount "$SRC"
losetup -d "$LOOP_SRC"
LOOP_SRC=""
rm -f "$RAW"

mkdir -p "$DST/tmp" "$DST/var/lib/apt/lists" "$DST/var/cache/apt/archives" "$DST/mnt/firmware"
chmod 1777 "$DST/tmp"

echo "[repack] Injecting SM-P350 mainline 6.12.1 kernel modules..."
if [ -L "$DST/lib" ]; then
    mkdir -p "$DST/usr/lib/modules"
    tar -C "$DST/usr" -xzf /work/out/modules.tar.gz
else
    mkdir -p "$DST/lib/modules"
    tar -C "$DST" -xzf /work/out/modules.tar.gz
fi
KVER=$(basename "$(ls -d "$DST"/usr/lib/modules/* "$DST"/lib/modules/* 2>/dev/null | head -n1)")
echo "[repack] Running depmod for $KVER..."
depmod -b "$DST" "$KVER"

echo "[repack] Applying SM-P350 device overlay, session config & systemd units..."
rm -f "$DST/etc/ubuntu-touch-session.d/android.conf" \
      "$DST/etc/ubuntu-touch-session.d/"*pdk*.conf \
      "$DST/etc/ubuntu-touch-session.d/"*vm*.conf \
      "$DST/etc/profile.d/ubuntu-touch-pdk.sh" \
      "$DST/etc/systemd/system/multi-user.target.wants/ubports-pdk-mount.service" \
      "$DST/etc/systemd/system/local-fs.target.wants/ubports-pdk-mount.service"

mkdir -p "$DST/etc/NetworkManager/conf.d" "$DST/etc/ubuntu-touch-session.d" \
         "$DST/etc/deviceinfo/devices" \
         "$DST/etc/modules-load.d" "$DST/etc/modprobe.d" \
         "$DST/etc/profile.d" "$DST/etc/environment.d" \
         "$DST/etc/systemd/system.conf.d" "$DST/etc/systemd/user.conf.d" \
         "$DST/etc/systemd/system/multi-user.target.wants" \
         "$DST/etc/ssh/sshd_config.d" "$DST/usr/local/sbin" "$DST/etc/default"

cp -a /work/rootfs/overlay/etc/deviceinfo/devices/samsung-gt58.yaml "$DST/etc/deviceinfo/devices/samsung-gt58.yaml"
cp -a /work/rootfs/overlay/etc/profile.d/90-hybris-tls.sh "$DST/etc/profile.d/90-hybris-tls.sh"
cp -a /work/rootfs/overlay/etc/environment.d/90-hybris-tls.conf "$DST/etc/environment.d/90-hybris-tls.conf"
cp -a /work/rootfs/overlay/etc/systemd/system.conf.d/90-hybris-tls.conf "$DST/etc/systemd/system.conf.d/90-hybris-tls.conf"
cp -a /work/rootfs/overlay/etc/systemd/user.conf.d/90-hybris-tls.conf "$DST/etc/systemd/user.conf.d/90-hybris-tls.conf"
cp -a /work/rootfs/overlay/etc/modprobe.d/sm-p350-audio-mute.conf "$DST/etc/modprobe.d/sm-p350-audio-mute.conf"
grep -q "GLIBC_TUNABLES" "$DST/etc/environment" 2>/dev/null || echo 'GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384' >> "$DST/etc/environment"

cp -a /work/rootfs/overlay/etc/fstab "$DST/etc/fstab"
cp -a /work/rootfs/overlay/etc/hostname "$DST/etc/hostname"
cp -a /work/rootfs/overlay/etc/hosts "$DST/etc/hosts"
cp -a /work/rootfs/overlay/etc/default/zramswap "$DST/etc/default/zramswap"
cp -a /work/rootfs/overlay/etc/modules-load.d/sm-p350.conf "$DST/etc/modules-load.d/sm-p350.conf"
cp -a /work/rootfs/overlay/etc/NetworkManager/conf.d/sm-p350-usb0-unmanaged.conf "$DST/etc/NetworkManager/conf.d/sm-p350-usb0-unmanaged.conf"
cp -a /work/rootfs/overlay/etc/ssh/sshd_config.d/90-sm-p350.conf "$DST/etc/ssh/sshd_config.d/90-sm-p350.conf"

# Install SM-P350 tablet session config under sm-p350.conf, android.conf and generic.conf
# so ubuntu-touch-session always picks portrait tablet mode (never PDK FORM_FACTOR=vm).
cp -a /work/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf "$DST/etc/ubuntu-touch-session.d/sm-p350.conf"
cp -a /work/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf "$DST/etc/ubuntu-touch-session.d/android.conf"
cp -a /work/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf "$DST/etc/ubuntu-touch-session.d/generic.conf"

cp -a /work/rootfs/overlay/etc/systemd/system/sm-p350-firmware.service "$DST/etc/systemd/system/sm-p350-firmware.service"
cp -a /work/rootfs/overlay/etc/systemd/system/sm-p350-usb-net.service "$DST/etc/systemd/system/sm-p350-usb-net.service"
cp -a /work/rootfs/overlay/etc/systemd/system/sm-p350-resize-rootfs.service "$DST/etc/systemd/system/sm-p350-resize-rootfs.service"
cp -a /work/rootfs/overlay/usr/local/sbin/sm-p350-extract-firmware.sh "$DST/usr/local/sbin/sm-p350-extract-firmware.sh"
cp -a /work/rootfs/overlay/usr/local/sbin/sm-p350-usb-net.sh "$DST/usr/local/sbin/sm-p350-usb-net.sh"
chmod +x "$DST/usr/local/sbin/sm-p350-extract-firmware.sh" "$DST/usr/local/sbin/sm-p350-usb-net.sh"

# Enable SM-P350 bring-up services + SSH
ln -sf /etc/systemd/system/sm-p350-resize-rootfs.service "$DST/etc/systemd/system/multi-user.target.wants/sm-p350-resize-rootfs.service"
ln -sf /etc/systemd/system/sm-p350-firmware.service "$DST/etc/systemd/system/multi-user.target.wants/sm-p350-firmware.service"
ln -sf /etc/systemd/system/sm-p350-usb-net.service "$DST/etc/systemd/system/multi-user.target.wants/sm-p350-usb-net.service"

if [ -f "$DST/usr/lib/systemd/system/ssh.service" ]; then
    ln -sf /usr/lib/systemd/system/ssh.service "$DST/etc/systemd/system/multi-user.target.wants/ssh.service"
elif [ -f "$DST/lib/systemd/system/ssh.service" ]; then
    ln -sf /lib/systemd/system/ssh.service "$DST/etc/systemd/system/multi-user.target.wants/ssh.service"
fi
rm -f "$DST/etc/ssh/sshd_not_to_be_run"

# Ensure UFW doesn't block SSH over usb0 during bring-up
if [ -f "$DST/etc/ufw/ufw.conf" ]; then
    sed -i 's/^ENABLED=yes/ENABLED=no/' "$DST/etc/ufw/ufw.conf"
fi

# Mask PDK/VM-only, GRUB, and conflicting Android USB gadget services
for svc in ubports-pdk-mount.service adbd.service usb-moded.service android-gadget-setup.service \
           grub-common.service grub-initrd-fallback.service; do
    ln -sf /dev/null "$DST/etc/systemd/system/$svc"
done

# Ensure phablet password is set to "phablet" (for SSH + sudo debugging)
HASH=$(openssl passwd -6 phablet)
for shf in "$DST/etc/shadow" "$DST/var/lib/extrausers/shadow"; do
    if [ -f "$shf" ] && grep -q "^phablet:" "$shf"; then
        awk -F: -v OFS=: -v h="$HASH" '$1=="phablet" {$2=h} {print}' "$shf" > "${shf}.new"
        chmod 640 "${shf}.new"
        mv "${shf}.new" "$shf"
        echo "[repack] Updated phablet password hash in ${shf#$DST}"
    fi
done

echo "[repack] Verifying Ubuntu Touch 24.04 mainline contents:"
for f in /sbin/init /usr/bin/lomiri /usr/sbin/lightdm /usr/sbin/sshd \
         /etc/ubuntu-touch-session.d/sm-p350.conf /etc/ubuntu-touch-session.d/android.conf \
         /etc/fstab /lib/firmware/qcom/a300_pm4.fw /lib/firmware/qcom/a300_pfp.fw; do
    if [ -e "$DST$f" ] || [ -L "$DST$f" ]; then
        echo "  OK: $f"
    else
        echo "  WARN missing: $f"
    fi
done
df -h "$DST"

sync
umount "$DST"
losetup -d "$LOOP_DST"
LOOP_DST=""

echo "[repack] Checking and compacting ext4 image (used + 512 MiB headroom)..."
e2fsck -fy "$EXT4" || true
MIN_BLOCKS=$(LC_ALL=C resize2fs -P "$EXT4" 2>/dev/null | grep -oE '[0-9]+$' | tail -n1 || true)
if [ -n "${MIN_BLOCKS:-}" ] && [ "${MIN_BLOCKS}" -gt 100000 ]; then
    MIN_MB=$(( (MIN_BLOCKS * 4096) / (1024 * 1024) + 1 ))
    TARGET_MB=$(( MIN_MB + 512 ))
    if [ "$TARGET_MB" -lt 7168 ]; then
        echo "[repack] Shrinking ext4 from 7168 MiB -> ${TARGET_MB} MiB (min ${MIN_MB} MiB + 512 MiB free)..."
        resize2fs "$EXT4" "${TARGET_MB}M"
        truncate -s "${TARGET_MB}M" "$EXT4"
        e2fsck -fy "$EXT4" || true
    fi
fi

chown "${HOST_UID}:${HOST_GID}" "$EXT4"
ls -lh "$EXT4"
echo "[repack] Inner container repack complete!"
