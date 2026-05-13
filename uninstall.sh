#!/usr/bin/env bash
# uninstall.sh — undo what install.sh did.
#
# What it does, in order:
#   1. dkms remove + delete /usr/src/<pkg>/.
#   2. depmod, so the kernel forgets about the .ko in /updates/dkms/.
#   3. Remove our convenience udev rule (.../99-uvcvideo-h264-theta.rules).
#   4. Restore any rule install.sh quarantined (the .disabled-by-…
#      suffix files).
#   5. Reload uvcvideo so the stock in-tree module loads.
#
# Idempotent: run it even if you're not sure something is installed.

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    exec sudo -- "$0" "$@"
fi

PACKAGE_NAME="uvcvideo-h264-l4t-r36"
PACKAGE_VERSION="0.1.0"
DKMS_NAME="${PACKAGE_NAME}/${PACKAGE_VERSION}"
DKMS_SRC_DIR="/usr/src/${PACKAGE_NAME}-${PACKAGE_VERSION}"
UDEV_RULE_DST="/etc/udev/rules.d/99-uvcvideo-h264-theta.rules"

log() { printf '\033[1;36m[uninstall]\033[0m %s\n' "$*"; }

# ── 1. DKMS ────────────────────────────────────────────────────────────────
if dkms status 2>/dev/null | grep -q "^${PACKAGE_NAME}"; then
    log "dkms remove $DKMS_NAME"
    dkms remove "$DKMS_NAME" --all 2>/dev/null || true
fi
if [[ -d "$DKMS_SRC_DIR" ]]; then
    log "rm -rf $DKMS_SRC_DIR"
    rm -rf "$DKMS_SRC_DIR"
fi
# Belt and braces: in case dkms remove didn't, blow away the installed .ko.
STALE_KO="/lib/modules/$(uname -r)/updates/dkms/uvcvideo.ko"
if [[ -f "$STALE_KO" ]]; then
    log "removing stale module: $STALE_KO"
    rm -f "$STALE_KO"
fi

# ── 2. depmod ─────────────────────────────────────────────────────────────
log "depmod -a"
depmod -a

# ── 3. remove our udev rule ───────────────────────────────────────────────
if [[ -f "$UDEV_RULE_DST" ]]; then
    log "removing $UDEV_RULE_DST"
    rm -f "$UDEV_RULE_DST"
fi

# ── 4. restore any quarantined Option-A-style rules ──────────────────────
shopt -s nullglob
restored=0
for d in /etc/udev/rules.d/*.disabled-by-uvcvideo-h264-dkms \
         /lib/udev/rules.d/*.disabled-by-uvcvideo-h264-dkms; do
    [[ -f "$d" ]] || continue
    orig="${d%.disabled-by-uvcvideo-h264-dkms}"
    log "restoring quarantined rule: $orig"
    mv "$d" "$orig"
    restored=1
done
shopt -u nullglob

udevadm control --reload-rules
udevadm trigger

# ── 5. reload uvcvideo (back to stock) ───────────────────────────────────
if lsmod | grep -q '^uvcvideo'; then
    log "reloading uvcvideo (back to in-tree v1.1.1)"
    rmmod uvcvideo 2>/dev/null || \
        log "  rmmod failed (module busy). Stock module will load on next plug or reboot."
fi
modprobe uvcvideo 2>/dev/null || true

# ── summary ───────────────────────────────────────────────────────────────
echo
log "current uvcvideo:"
modinfo uvcvideo | awk '/^(filename|version|srcversion):/ {print "  " $0}'
if [[ $restored -eq 1 ]]; then
    echo
    log "Some Option-A-style udev rules were restored."
    log "If you don't intend to use libuvc-theta, you can delete them."
fi
echo
log "Done."
