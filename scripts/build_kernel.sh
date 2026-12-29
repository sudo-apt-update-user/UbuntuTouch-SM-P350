#!/usr/bin/env bash
# Build 64-bit Mainline Linux kernel (msm8916/6.12.1), DTB, modules, initramfs,
# and fastboot-bootable boot image for Samsung SM-P350 (gt5note8wifi).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
OUT_DIR="${ROOT_DIR}/out"
KBUILD_OUT="${OUT_DIR}/kbuild"
MOD_STAGE="${OUT_DIR}/modules_stage"
INITRD_DIR="${OUT_DIR}/initramfs_stage"
BB_BIN="${ROOT_DIR}/work/dl/bb-extract/usr/bin/busybox"

mkdir -p "${OUT_DIR}" "${KBUILD_OUT}" "${ROOT_DIR}/prebuilt"

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-
JOBS="$(nproc)"

echo "==> [1/5] Configuring msm8916_defconfig + sm-p350-ubuntutouch.fragment"
make -C "${LINUX_DIR}" O="${KBUILD_OUT}" msm8916_defconfig
"${LINUX_DIR}/scripts/kconfig/merge_config.sh" -m -O "${KBUILD_OUT}" \
  "${KBUILD_OUT}/.config" \
  "${ROOT_DIR}/kernel/configs/sm-p350-ubuntutouch.fragment"
make -C "${LINUX_DIR}" O="${KBUILD_OUT}" olddefconfig

echo "==> [2/5] Compiling Image.gz, msm8916-samsung-gt58.dtb, and modules (${JOBS} jobs)"
make -C "${LINUX_DIR}" O="${KBUILD_OUT}" -j"${JOBS}" Image.gz qcom/msm8916-samsung-gt58.dtb modules

echo "==> [3/5] Packaging kernel modules -> out/modules.tar.gz"
rm -rf "${MOD_STAGE}"
mkdir -p "${MOD_STAGE}"
make -C "${LINUX_DIR}" O="${KBUILD_OUT}" INSTALL_MOD_PATH="${MOD_STAGE}" INSTALL_MOD_STRIP=1 modules_install
tar -C "${MOD_STAGE}" -czf "${OUT_DIR}/modules.tar.gz" lib/modules

echo "==> [4/5] Building ARM64 initramfs -> out/initramfs.cpio.gz"
if [[ ! -x "${BB_BIN}" ]]; then
  echo "ERROR: Missing static arm64 busybox at ${BB_BIN}" >&2
  exit 1
fi
rm -rf "${INITRD_DIR}"
mkdir -p "${INITRD_DIR}"/{bin,sbin,etc,proc,sys,dev,run,tmp,newroot,mnt/fw,var/lib/misc}
cp "${BB_BIN}" "${INITRD_DIR}/bin/busybox"
chmod 0755 "${INITRD_DIR}/bin/busybox"
ln -sf busybox "${INITRD_DIR}/bin/sh"
cp "${ROOT_DIR}/initramfs/init" "${INITRD_DIR}/init"
chmod 0755 "${INITRD_DIR}/init"

(
  cd "${INITRD_DIR}"
  find . | cpio -H newc -o --quiet | gzip -9 > "${OUT_DIR}/initramfs.cpio.gz"
)

echo "==> [5/5] Packing fastboot boot image -> prebuilt/boot-bringup-sm-p350.img"
IMAGE_GZ="${KBUILD_OUT}/arch/arm64/boot/Image.gz"
DTB="${KBUILD_OUT}/arch/arm64/boot/dts/qcom/msm8916-samsung-gt58.dtb"
cat "${IMAGE_GZ}" "${DTB}" > "${OUT_DIR}/Image.gz-dtb"

python3 "${ROOT_DIR}/scripts/mkbootimg_v0.py" \
  --kernel "${OUT_DIR}/Image.gz-dtb" \
  --ramdisk "${OUT_DIR}/initramfs.cpio.gz" \
  --base 0x80000000 \
  --pagesize 2048 \
  --kernel_offset 0x00080000 \
  --ramdisk_offset 0x02000000 \
  --tags_offset 0x01e00000 \
  --cmdline "console=tty0 fbcon=font:TER16x32 clk_ignore_unused pd_ignore_unused" \
  --seandroid \
  --output "${ROOT_DIR}/prebuilt/boot-bringup-sm-p350.img"

cp "${DTB}" "${OUT_DIR}/msm8916-samsung-gt58.dtb"
cp "${IMAGE_GZ}" "${OUT_DIR}/Image.gz"

echo "==> Build complete:"
ls -lh "${ROOT_DIR}/prebuilt/boot-bringup-sm-p350.img" "${OUT_DIR}/Image.gz-dtb" "${OUT_DIR}/initramfs.cpio.gz" "${OUT_DIR}/modules.tar.gz"
