#!/usr/bin/env bash
# Build flashable Ubuntu Touch 24.04-2.x LTS Mainline (ARM64) userdata sparse image
# for Samsung Galaxy Tab A 8.0 S Pen (SM-P350 / APQ8016) by repacking the official
# UBports CI mainline ARM64 rootfs natively on x86_64 (zero QEMU dpkg overhead).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PDK_URL="${PDK_URL:-https://ci.ubports.com/job/ubuntu-touch-rootfs/job/ubports%252F24.04-2.x/lastSuccessfulBuild/artifact/ubuntu-touch-pdk-img-arm64.raw.xz}"
DL_DIR="${ROOT_DIR}/work/dl"
PDK_XZ="${DL_DIR}/ubuntu-touch-pdk-img-arm64.raw.xz"
OUT_DIR="${ROOT_DIR}/out"
RAW_EXT4="${OUT_DIR}/ubuntu-touch-24.04-sm-p350-userdata.ext4"
SIMG="${OUT_DIR}/ubuntu-touch-24.04-sm-p350-userdata.simg"
SIMG_XZ="${SIMG}.xz"

if [ ! -f "${OUT_DIR}/modules.tar.gz" ]; then
    echo "ERROR: ${OUT_DIR}/modules.tar.gz not found. Run scripts/build_kernel.sh first." >&2
    exit 1
fi

mkdir -p "${DL_DIR}" "${OUT_DIR}"

echo "=== [1/4] Downloading official UBports 24.04-2.x Mainline ARM64 image ==="
python3 "${ROOT_DIR}/scripts/download_pdk.py" "${PDK_URL}" "${PDK_XZ}" 8

echo "=== [2/4] Repacking rootfs + injecting SM-P350 kernel modules & config (native amd64 Docker) ==="
docker run --rm --privileged --platform=linux/amd64 \
    -v "${ROOT_DIR}:/work" \
    ubuntu:24.04 bash /work/scripts/repack_inner.sh "$(id -u)" "$(id -g)"

echo "=== [3/4] Converting ext4 -> Android sparse image (img2simg) ==="
rm -f "${SIMG}" "${SIMG_XZ}"
img2simg "${RAW_EXT4}" "${SIMG}"
rm -f "${RAW_EXT4}"

echo "=== [4/4] Compressing sparse image with xz -T0 -3 ==="
xz -T0 -3 -k -f "${SIMG}"

echo "=== DONE! Output artifacts ==="
ls -lh "${SIMG}" "${SIMG_XZ}"
sha256sum "${SIMG}" "${SIMG_XZ}" | tee "${OUT_DIR}/SHA256SUMS-rootfs.txt"
