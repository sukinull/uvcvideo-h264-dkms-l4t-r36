#!/usr/bin/env bash
# install.sh — top-level installer.
#
# What it does, in order:
#   1. Sanity-check the build environment (DKMS, patch, kernel headers).
#   2. Quarantine any udev rule that would unbind uvcvideo from the
#      THETA (typical of libuvc-theta tutorials — see
#      scripts/disable-conflicting-udev.sh).
#   3. Install our convenience udev rule (/dev/theta-v symlink etc.).
#   4. Hand the package to DKMS, build, install, depmod.
#   5. Reload uvcvideo so the patched module is live without a reboot.
#
# Idempotent: re-running is safe.
#
# Pass --no-reload to skip the rmmod/modprobe at the end (useful if you
# can't unload uvcvideo because something has /dev/video* open).

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    exec sudo -- "$0" "$@"
fi

NO_RELOAD=0
for arg in "$@"; do
    case "$arg" in
        --no-reload) NO_RELOAD=1 ;;
        -h|--help)
            sed -n '2,18p' "$0"
            exit 0 ;;
        *) echo "unknown arg: $arg" >&2; exit 2 ;;
    esac
done

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_NAME="uvcvideo-h264-l4t-r36"
PACKAGE_VERSION="0.1.0"
DKMS_NAME="${PACKAGE_NAME}/${PACKAGE_VERSION}"
DKMS_SRC_DIR="/usr/src/${PACKAGE_NAME}-${PACKAGE_VERSION}"
UDEV_RULE_SRC="${PROJECT}/udev/99-uvcvideo-h264-theta.rules"
UDEV_RULE_DST="/etc/udev/rules.d/99-uvcvideo-h264-theta.rules"

log() { printf '\033[1;36m[install]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[install] error:\033[0m %s\n' "$*" >&2; exit 1; }

# ── 1. deps ────────────────────────────────────────────────────────────────
log "checking build dependencies"
for cmd in dkms patch make python3 udevadm; do
    command -v "$cmd" >/dev/null || die "$cmd not found in PATH"
done
KVER="$(uname -r)"
[[ -d "/lib/modules/${KVER}/build" ]] || \
    die "/lib/modules/${KVER}/build missing. Install nvidia-l4t-kernel-headers (Jetson) or linux-headers-${KVER} (generic)."

# ── 2. quarantine conflicting udev rules (libuvc-theta unbind-style) ──────
log "scanning for conflicting udev rules"
"${PROJECT}/scripts/disable-conflicting-udev.sh"

# ── 3. install convenience udev rule ──────────────────────────────────────
log "installing udev rule -> ${UDEV_RULE_DST}"
install -m 0644 "$UDEV_RULE_SRC" "$UDEV_RULE_DST"
udevadm control --reload-rules
udevadm trigger

# ── 4. DKMS lifecycle ─────────────────────────────────────────────────────
log "staging source tree -> ${DKMS_SRC_DIR}"
mkdir -p "$DKMS_SRC_DIR"
# Copy everything DKMS needs to rebuild on future kernel updates: the
# config, the patches, the prepare hook, and the Makefile (for prepare).
cp -a "${PROJECT}/dkms.conf" "${PROJECT}/Makefile" "${PROJECT}/src" "$DKMS_SRC_DIR/"

log "dkms add (skip if already added)"
dkms add -m "$PACKAGE_NAME" -v "$PACKAGE_VERSION" 2>/dev/null || \
    log "  already added, continuing"

log "dkms build $DKMS_NAME"
dkms build "$DKMS_NAME"

# --force overrides DKMS's "module version sanity check". Our patched
# uvcvideo keeps MODULE_VERSION="1.1.1" (matching upstream) so DKMS sees
# the in-tree module as "not older" and refuses without --force. We
# always want to shadow whatever uvcvideo NVIDIA ships.
log "dkms install --force $DKMS_NAME"
dkms install --force "$DKMS_NAME"

log "depmod -a"
depmod -a

# ── 5. reload uvcvideo so the new module takes effect now ─────────────────
if [[ $NO_RELOAD -eq 1 ]]; then
    log "skipping module reload (--no-reload). Run: sudo rmmod uvcvideo && sudo modprobe uvcvideo"
else
    if lsmod | grep -q '^uvcvideo'; then
        log "reloading uvcvideo"
        if ! rmmod uvcvideo 2>/dev/null; then
            log "  rmmod failed (camera node may be open). The new module will activate on next plug or reboot."
        fi
    fi
    modprobe uvcvideo 2>/dev/null || true
fi

# ── summary ────────────────────────────────────────────────────────────────
echo
log "current uvcvideo:"
modinfo uvcvideo | awk '/^(filename|version|srcversion):/ {print "  " $0}'
echo
echo "  Next:"
echo "    plug the THETA V in LIVE UVC mode, then"
echo "    ${PROJECT}/tests/test-theta-v.sh"
