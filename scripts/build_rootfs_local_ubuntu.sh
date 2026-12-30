#!/usr/bin/env bash
# Native Ubuntu host builder (no Docker, no kernel compilation required!)
# Builds out/ubuntu-touch-24.04-sm-p350-userdata.simg directly on an Ubuntu PC
# (e.g. HP Victus) using the prebuilt mainline 6.12.1 modules and SM-P350 overlay.
set -euo pipefail
export LC_ALL=C LANG=C

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run with sudo: sudo $0" >&2
    exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PDK_URL="${PDK_URL:-https://ci.ubports.com/job/ubuntu-touch-rootfs/job/ubports%252F24.04-2.x/lastSuccessfulBuild/artifact/ubuntu-touch-pdk-img-arm64.raw.xz}"
DL_DIR="${ROOT_DIR}/work/dl"
PDK_XZ="${DL_DIR}/ubuntu-touch-pdk-img-arm64.raw.xz"
OUT_DIR="${ROOT_DIR}/out"
WORK="${ROOT_DIR}/work/repack_host"
RAW="${WORK}/pdk.raw"
EXT4="${OUT_DIR}/ubuntu-touch-24.04-sm-p350-userdata.ext4"
SIMG="${OUT_DIR}/ubuntu-touch-24.04-sm-p350-userdata.simg"
SRC="${WORK}/mnt_src"
DST="${WORK}/mnt_dst"
MODULES_TGZ="${ROOT_DIR}/prebuilt/modules-6.12.1-sm-p350.tar.gz"
[ -f "${OUT_DIR}/modules.tar.gz" ] && MODULES_TGZ="${OUT_DIR}/modules.tar.gz"

if [ ! -f "${MODULES_TGZ}" ]; then
    echo "ERROR: Kernel modules tarball not found at ${MODULES_TGZ}" >&2
    exit 1
fi

REAL_USER="${SUDO_USER:-root}"
REAL_UID="$(id -u "${REAL_USER}")"
REAL_GID="$(id -g "${REAL_USER}")"

LOOP_SRC=""
LOOP_DST=""

cleanup() {
    set +e
    umount "${SRC}" 2>/dev/null || true
    umount "${DST}" 2>/dev/null || true
    [ -n "${LOOP_SRC}" ] && losetup -d "${LOOP_SRC}" 2>/dev/null || true
    [ -n "${LOOP_DST}" ] && losetup -d "${LOOP_DST}" 2>/dev/null || true
    rm -rf "${WORK}" "${EXT4}"
}
trap cleanup EXIT

echo "=== [1/4] Checking required Ubuntu tools ==="
MISSING=""
for bin_pkg in "xz:xz-utils" "mke2fs:e2fsprogs" "parted:parted" "depmod:kmod" \
               "zstd:zstd" "openssl:openssl" "rsync:rsync" "img2simg:android-sdk-libsparse-utils" \
               "fastboot:android-sdk-platform-tools-common" "python3:python3"; do
    bin="${bin_pkg%%:*}"
    pkg="${bin_pkg##*:}"
    if ! command -v "${bin}" >/dev/null 2>&1; then
        [ "${bin}" = "fastboot" ] && pkg="fastboot"
        MISSING="${MISSING} ${pkg}"
    fi
done
if [ -n "${MISSING}" ]; then
    echo "[host] Installing missing packages:${MISSING}"
    apt-get update -qq
    apt-get install -y ${MISSING}
fi

mkdir -p "${DL_DIR}" "${OUT_DIR}" "${WORK}" "${SRC}" "${DST}"

echo "=== [2/4] Downloading official UBports 24.04-2.x Mainline ARM64 image (3.34 GiB) ==="
python3 "${ROOT_DIR}/scripts/download_pdk.py" "${PDK_URL}" "${PDK_XZ}" 8

echo "=== [3/4] Repacking rootfs + injecting SM-P350 6.12.1 modules, GPU firmware & tablet config ==="
echo "[repack] Decompressing ubuntu-touch-pdk-img-arm64.raw.xz..."
xz -dc "${PDK_XZ}" > "${RAW}"

read -r P3_OFF P3_SIZ < <(
    parted -ms "${RAW}" unit B print \
    | awk -F: '$5 == "ext4" {gsub(/B/,"",$2); gsub(/B/,"",$4); print $2, $4; exit}'
)
if [ -z "${P3_OFF:-}" ] || [ -z "${P3_SIZ:-}" ]; then
    echo "ERROR: Could not locate ext4 partition in ${RAW}" >&2
    exit 1
fi
LOOP_SRC=$(losetup -f --show --offset "${P3_OFF}" --sizelimit "${P3_SIZ}" "${RAW}")
mount -t ext4 -o ro "${LOOP_SRC}" "${SRC}"

rm -f "${EXT4}" "${SIMG}"
truncate -s 7168M "${EXT4}"
mke2fs -t ext4 -L UBUNTU_TOUCH -b 4096 -i 8192 -O ^metadata_csum_seed,^orphan_file "${EXT4}" >/dev/null
LOOP_DST=$(losetup -f --show "${EXT4}")
mount -t ext4 -o rw,noatime "${LOOP_DST}" "${DST}"

echo "[repack] Copying rootfs via rsync -aHAX (trimming VM kernels, caches & non-qcom firmware)..."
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
    "${SRC}/" "${DST}/"

echo "[repack] Keeping Adreno 306, Venus 1.8 & regulatory.db firmware..."
SRC_FW="${SRC}/usr/lib/firmware"
[ ! -d "${SRC_FW}" ] && SRC_FW="${SRC}/lib/firmware"
DST_FW="${DST}/usr/lib/firmware"
[ ! -d "${DST}/usr/lib/firmware" ] && [ ! -L "${DST}/lib" ] && DST_FW="${DST}/lib/firmware"
mkdir -p "${DST_FW}/qcom/venus-1.8" "${DST_FW}/wlan/prima"
if [ -d "${SRC_FW}" ]; then
    cp -a "${SRC_FW}"/regulatory.db* "${DST_FW}/" 2>/dev/null || true
    cp -a "${SRC_FW}"/qcom/a300_* "${DST_FW}/qcom/" 2>/dev/null || true
    cp -a "${SRC_FW}"/qcom/venus-1.8/* "${DST_FW}/qcom/venus-1.8/" 2>/dev/null || true
    cp -a "${SRC_FW}"/qcom/NOTICE* "${DST_FW}/qcom/" 2>/dev/null || true
    find "${DST_FW}" -type f -name "*.zst" -exec zstd -dq --rm {} +
fi

umount "${SRC}"
losetup -d "${LOOP_SRC}"
LOOP_SRC=""
rm -f "${RAW}"

mkdir -p "${DST}/tmp" "${DST}/var/lib/apt/lists" "${DST}/var/cache/apt/archives" "${DST}/mnt/firmware"
chmod 1777 "${DST}/tmp"

echo "[repack] Injecting SM-P350 mainline 6.12.1 kernel modules..."
if [ -L "${DST}/lib" ]; then
    mkdir -p "${DST}/usr/lib/modules"
    tar -C "${DST}/usr" -xzf "${MODULES_TGZ}"
else
    mkdir -p "${DST}/lib/modules"
    tar -C "${DST}" -xzf "${MODULES_TGZ}"
fi
KVER=$(basename "$(ls -d "${DST}"/usr/lib/modules/* "${DST}"/lib/modules/* 2>/dev/null | head -n1)")
depmod -b "${DST}" "${KVER}"

echo "[repack] Applying SM-P350 tablet overlay, deviceinfo, firmware extractor & SSH..."
rm -f "${DST}/etc/ubuntu-touch-session.d/android.conf" \
      "${DST}/etc/ubuntu-touch-session.d/"*pdk*.conf \
      "${DST}/etc/ubuntu-touch-session.d/"*vm*.conf \
      "${DST}/etc/profile.d/ubuntu-touch-pdk.sh" \
      "${DST}/etc/systemd/system/multi-user.target.wants/ubports-pdk-mount.service" \
      "${DST}/etc/systemd/system/local-fs.target.wants/ubports-pdk-mount.service"

mkdir -p "${DST}/etc/NetworkManager/conf.d" "${DST}/etc/ubuntu-touch-session.d" \
         "${DST}/etc/deviceinfo/devices" "${DST}/etc/modules-load.d" "${DST}/etc/modprobe.d" \
         "${DST}/etc/profile.d" "${DST}/etc/environment.d" \
         "${DST}/etc/systemd/system.conf.d" "${DST}/etc/systemd/user.conf.d" \
         "${DST}/etc/systemd/system/multi-user.target.wants" \
         "${DST}/etc/ssh/sshd_config.d" "${DST}/usr/local/sbin" "${DST}/etc/default"

cp -a "${ROOT_DIR}/rootfs/overlay/etc/deviceinfo/devices/samsung-gt58.yaml" "${DST}/etc/deviceinfo/devices/samsung-gt58.yaml"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/profile.d/90-hybris-tls.sh" "${DST}/etc/profile.d/90-hybris-tls.sh"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/environment.d/90-hybris-tls.conf" "${DST}/etc/environment.d/90-hybris-tls.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/systemd/system.conf.d/90-hybris-tls.conf" "${DST}/etc/systemd/system.conf.d/90-hybris-tls.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/systemd/user.conf.d/90-hybris-tls.conf" "${DST}/etc/systemd/user.conf.d/90-hybris-tls.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/modprobe.d/sm-p350-audio-mute.conf" "${DST}/etc/modprobe.d/sm-p350-audio-mute.conf"
grep -q "GLIBC_TUNABLES" "${DST}/etc/environment" 2>/dev/null || echo 'GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384' >> "${DST}/etc/environment"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/fstab" "${DST}/etc/fstab"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/hostname" "${DST}/etc/hostname"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/hosts" "${DST}/etc/hosts"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/default/zramswap" "${DST}/etc/default/zramswap"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/modules-load.d/sm-p350.conf" "${DST}/etc/modules-load.d/sm-p350.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/NetworkManager/conf.d/sm-p350-usb0-unmanaged.conf" "${DST}/etc/NetworkManager/conf.d/sm-p350-usb0-unmanaged.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/ssh/sshd_config.d/90-sm-p350.conf" "${DST}/etc/ssh/sshd_config.d/90-sm-p350.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf" "${DST}/etc/ubuntu-touch-session.d/sm-p350.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf" "${DST}/etc/ubuntu-touch-session.d/android.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/ubuntu-touch-session.d/sm-p350.conf" "${DST}/etc/ubuntu-touch-session.d/generic.conf"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/systemd/system/sm-p350-firmware.service" "${DST}/etc/systemd/system/sm-p350-firmware.service"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/systemd/system/sm-p350-usb-net.service" "${DST}/etc/systemd/system/sm-p350-usb-net.service"
cp -a "${ROOT_DIR}/rootfs/overlay/etc/systemd/system/sm-p350-resize-rootfs.service" "${DST}/etc/systemd/system/sm-p350-resize-rootfs.service"
cp -a "${ROOT_DIR}/rootfs/overlay/usr/local/sbin/sm-p350-extract-firmware.sh" "${DST}/usr/local/sbin/sm-p350-extract-firmware.sh"
cp -a "${ROOT_DIR}/rootfs/overlay/usr/local/sbin/sm-p350-usb-net.sh" "${DST}/usr/local/sbin/sm-p350-usb-net.sh"
chmod +x "${DST}/usr/local/sbin/sm-p350-extract-firmware.sh" "${DST}/usr/local/sbin/sm-p350-usb-net.sh"

ln -sf /etc/systemd/system/sm-p350-resize-rootfs.service "${DST}/etc/systemd/system/multi-user.target.wants/sm-p350-resize-rootfs.service"
ln -sf /etc/systemd/system/sm-p350-firmware.service "${DST}/etc/systemd/system/multi-user.target.wants/sm-p350-firmware.service"
ln -sf /etc/systemd/system/sm-p350-usb-net.service "${DST}/etc/systemd/system/multi-user.target.wants/sm-p350-usb-net.service"

if [ -f "${DST}/usr/lib/systemd/system/ssh.service" ]; then
    ln -sf /usr/lib/systemd/system/ssh.service "${DST}/etc/systemd/system/multi-user.target.wants/ssh.service"
elif [ -f "${DST}/lib/systemd/system/ssh.service" ]; then
    ln -sf /lib/systemd/system/ssh.service "${DST}/etc/systemd/system/multi-user.target.wants/ssh.service"
fi
rm -f "${DST}/etc/ssh/sshd_not_to_be_run"

if [ -f "${DST}/etc/ufw/ufw.conf" ]; then
    sed -i 's/^ENABLED=yes/ENABLED=no/' "${DST}/etc/ufw/ufw.conf"
fi

for svc in ubports-pdk-mount.service adbd.service usb-moded.service android-gadget-setup.service \
           grub-common.service grub-initrd-fallback.service; do
    ln -sf /dev/null "${DST}/etc/systemd/system/${svc}"
done

HASH=$(openssl passwd -6 phablet)
for shf in "${DST}/etc/shadow" "${DST}/var/lib/extrausers/shadow"; do
    if [ -f "${shf}" ] && grep -q "^phablet:" "${shf}"; then
        awk -F: -v OFS=: -v h="${HASH}" '$1=="phablet" {$2=h} {print}' "${shf}" > "${shf}.new"
        chmod 640 "${shf}.new"
        mv "${shf}.new" "${shf}"
    fi
done

sync
umount "${DST}"
losetup -d "${LOOP_DST}"
LOOP_DST=""

echo "[repack] Checking and compacting ext4..."
e2fsck -fy "${EXT4}" || true
MIN_BLOCKS=$(LC_ALL=C resize2fs -P "${EXT4}" 2>/dev/null | grep -oE '[0-9]+$' | tail -n1 || true)
if [ -n "${MIN_BLOCKS:-}" ] && [ "${MIN_BLOCKS}" -gt 100000 ]; then
    MIN_MB=$(( (MIN_BLOCKS * 4096) / (1024 * 1024) + 1 ))
    TARGET_MB=$(( MIN_MB + 512 ))
    if [ "${TARGET_MB}" -lt 7168 ]; then
        echo "[repack] Shrinking ext4 from 7168 MiB -> ${TARGET_MB} MiB (min ${MIN_MB} MiB + 512 MiB free)..."
        resize2fs "${EXT4}" "${TARGET_MB}M"
        truncate -s "${TARGET_MB}M" "${EXT4}"
        e2fsck -fy "${EXT4}" || true
    fi
else
    echo "[repack] Skipping shrink (could not parse resize2fs -P); keeping 7168 MiB ext4 (img2simg omits empty blocks)."
fi

echo "=== [4/4] Converting ext4 -> Android sparse image (img2simg) ==="
img2simg "${EXT4}" "${SIMG}"
rm -f "${EXT4}"
chown "${REAL_UID}:${REAL_GID}" "${SIMG}"

echo ""
echo "=================================================================="
echo " READY TO FLASH TO SM-P350 (put tablet into lk2nd Fastboot mode):"
echo "   sudo fastboot flash userdata ${SIMG}"
echo "   sudo fastboot boot ${ROOT_DIR}/prebuilt/boot-bringup-sm-p350.img"
echo "=================================================================="
ls -lh "${SIMG}"
