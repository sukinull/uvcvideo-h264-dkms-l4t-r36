#!/usr/bin/env bash
# src/prepare.sh — DKMS PRE_BUILD hook.
#
# DKMS invokes us from the source tree of the package (the directory that
# contains dkms.conf). Our job:
#   1. Find the running kernel's drivers/media/usb/uvc/ source.
#   2. Copy it into build/drivers/media/usb/uvc/.
#   3. Apply every src/patches/*.patch in lexical order.
#   4. Drop in a Kbuild so `make M=...` knows what to build.
#
# The build tree is rebuilt fresh on every DKMS build, so this script does
# not need to be idempotent — but it is, for the sake of devs who like to
# re-run it by hand.

set -euo pipefail

# DKMS exports `kernelver` (the kernel we're building for) and `kernel_source_dir`.
# When run by hand outside DKMS, fall back to the running kernel.
KVER="${kernelver:-$(uname -r)}"
KSRC="${kernel_source_dir:-/lib/modules/${KVER}/build}"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "${SELF_DIR}/.." && pwd)"   # repo root / DKMS source tree

BUILD_ROOT="${PKG_DIR}/build"
BUILD_DIR="${BUILD_ROOT}/drivers/media/usb/uvc"
PATCH_DIR="${PKG_DIR}/src/patches"

# 1. Locate the uvc source. Order matters: prefer the standalone kernel-jammy-src
#    tree NVIDIA ships (more complete) before falling back to the headers tree.
declare -a UVC_CANDIDATES=(
    "/usr/src/kernel/kernel-jammy-src/drivers/media/usb/uvc"
    "${KSRC}/drivers/media/usb/uvc"
    "/usr/src/linux-headers-${KVER}/3rdparty/canonical/linux-jammy/kernel-source/drivers/media/usb/uvc"
)

UVC_SRC=""
for cand in "${UVC_CANDIDATES[@]}"; do
    if [[ -f "${cand}/uvc_driver.c" && -f "${cand}/uvcvideo.h" ]]; then
        UVC_SRC="$cand"
        break
    fi
done

if [[ -z "$UVC_SRC" ]]; then
    cat >&2 <<EOF
[prepare] cannot locate drivers/media/usb/uvc/ for kernel ${KVER}.
[prepare] Tried:
$(printf '  %s\n' "${UVC_CANDIDATES[@]}")
[prepare] Install the L4T kernel source:
    sudo apt install nvidia-l4t-kernel-headers
[prepare] or point the script at a known-good path with:
    KSRC_UVC=/path/to/drivers/media/usb/uvc $0
EOF
    exit 1
fi

# Allow an explicit override (handy for CI and exotic trees).
if [[ -n "${KSRC_UVC:-}" ]]; then
    UVC_SRC="$KSRC_UVC"
fi

echo "[prepare] kernel        : ${KVER}"
echo "[prepare] uvc source    : ${UVC_SRC}"
echo "[prepare] build target  : ${BUILD_DIR}"

# 2. Fresh copy.
rm -rf "${PKG_DIR}/build"
mkdir -p "${BUILD_DIR}"
cp -a "${UVC_SRC}"/*.{c,h} "${BUILD_DIR}/"

# 3. Apply patches in lexical order.
shopt -s nullglob
mapfile -t PATCHES < <(find "$PATCH_DIR" -maxdepth 1 -name '*.patch' | sort)
shopt -u nullglob

if [[ ${#PATCHES[@]} -eq 0 ]]; then
    echo "[prepare] error: no patches found in ${PATCH_DIR}" >&2
    exit 1
fi

# Patches use a/drivers/media/usb/uvc/foo paths, so apply from BUILD_ROOT
# which has drivers/media/usb/uvc/ as a real subdirectory.
for p in "${PATCHES[@]}"; do
    echo "[prepare]   applying $(basename "$p")"
    if ! ( cd "$BUILD_ROOT" && patch --no-backup-if-mismatch -p1 -F2 < "$p" ); then
        echo "[prepare] error: patch $(basename "$p") failed to apply" >&2
        exit 1
    fi
done

# 4. Kbuild for the out-of-tree build. Mirrors the in-tree Makefile with
#    CONFIG_MEDIA_CONTROLLER=y resolved (L4T has it).
cat > "${BUILD_DIR}/Kbuild" <<'KBUILD'
# SPDX-License-Identifier: GPL-2.0
uvcvideo-objs := uvc_driver.o uvc_queue.o uvc_v4l2.o uvc_video.o \
                 uvc_ctrl.o uvc_status.o uvc_isight.o uvc_debugfs.o \
                 uvc_metadata.o uvc_entity.o
obj-m += uvcvideo.o
KBUILD

echo "[prepare] done."
