#!/usr/bin/env bash
# tests/test-theta-v.sh — post-install regression test against a real THETA V.
#
# Idempotent. Exits 0 if everything checks out, non-zero on the first failure.
# Designed to be runnable from CI on a Jetson with a THETA V plugged in.

set -euo pipefail

THETA_VID="05ca"
THETA_PIDS=("2712" "2715" "2717")   # V / Z1 / X

PASS=0; FAIL=0
pass() { printf '  \033[1;32m✓\033[0m %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  \033[1;31m✗\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }
bar()  { printf '\n\033[1;36m── %s ──\033[0m\n' "$*"; }

bar "no udev rule is unbinding uvcvideo from the THETA"
# A rule with both 05ca:27xx and `uvcvideo/unbind` (typical of libuvc-theta
# setup guides) will silently neutralise the patched module. Catch it.
CONFLICTING_RULES=()
for r in /etc/udev/rules.d/*.rules /lib/udev/rules.d/*.rules; do
    [ -f "$r" ] || continue
    if grep -lE '05ca.*(2712|2715|2717)' "$r" 2>/dev/null | \
         xargs -r grep -lE 'uvcvideo/unbind' >/dev/null 2>&1; then
        CONFLICTING_RULES+=("$r")
    fi
done
if [[ ${#CONFLICTING_RULES[@]} -eq 0 ]]; then
    pass "no conflicting udev rules found"
else
    for r in "${CONFLICTING_RULES[@]}"; do
        fail "conflicting unbind rule: $r"
    done
    echo "    Disable with: sudo mv <rule> <rule>.disabled  &&  sudo udevadm control --reload-rules"
fi

bar "patched uvcvideo is loaded"
fname=$(modinfo uvcvideo 2>/dev/null | awk '/^filename:/ {print $2}')
# DKMS installs into /lib/modules/<kver>/updates/dkms/ (modern DKMS).
# Older DKMS / manual installs may land in /lib/modules/<kver>/updates/.
# Accept either; reject only the in-tree path under kernel/.
if [[ "$fname" == */updates/*uvcvideo.ko ]]; then
    pass "patched module loaded from $fname"
else
    fail "module is from $fname (expected somewhere under /updates/). 'make install' first?"
fi

bar "THETA on USB?"
THETA_USB=""
for pid in "${THETA_PIDS[@]}"; do
    if lsusb | grep -q "${THETA_VID}:${pid}"; then
        THETA_USB="${THETA_VID}:${pid}"
        pass "found ${THETA_USB}"
        break
    fi
done
if [[ -z "$THETA_USB" ]]; then
    fail "no Ricoh THETA on USB. Plug in (Live mode: hold Mode, press Power)."
    exit 1
fi

bar "uvcvideo is bound to the THETA's VideoStreaming interface (interface 2)"
# Don't trust dmesg history — it may show stale failure lines from before the
# patched module was loaded. /sys reflects the CURRENT binding.
bus=$(lsusb | awk -v id="${THETA_USB}" '$0 ~ id { gsub(":",""); print $2 }')
dev=$(lsusb | awk -v id="${THETA_USB}" '$0 ~ id { gsub(":",""); print $4 }')
# /sys/bus/usb/devices/<port>/<port>:cfg.iface  where iface 2 = VideoStreaming
THETA_SYSPATH=$(udevadm info --query=path --name="/dev/bus/usb/${bus}/${dev}" 2>/dev/null)
# THETA_SYSPATH is relative to /sys, e.g. /devices/.../1-4.4
busport=$(basename "$THETA_SYSPATH")
streaming_iface="/sys/bus/usb/devices/${busport}:1.2"
driver=$(readlink "${streaming_iface}/driver" 2>/dev/null | xargs -n1 basename 2>/dev/null)
if [[ "$driver" == "uvcvideo" ]]; then
    pass "VideoStreaming interface ${busport}:1.2 is bound to uvcvideo"
else
    fail "VideoStreaming interface ${busport}:1.2 driver is '${driver:-<none>}' (expected 'uvcvideo'). Try replugging the camera."
fi

bar "v4l2 device node"
# Find the THETA-owned video node. v4l2-ctl --list-devices groups nodes by card.
if ! command -v v4l2-ctl >/dev/null; then
    fail "v4l2-ctl missing — apt install v4l-utils"
    exit 1
fi
DEV=""
while IFS= read -r line; do
    if [[ "$line" =~ RICOH ]]; then card="$line"; continue; fi
    if [[ "${card:-}" =~ RICOH && "$line" =~ /dev/video[0-9]+ ]]; then
        DEV="$(echo "$line" | tr -d '[:space:]')"
        break
    fi
done < <(v4l2-ctl --list-devices)
if [[ -n "$DEV" ]]; then
    pass "THETA at $DEV"
else
    fail "no /dev/video* belongs to RICOH"
    exit 1
fi

bar "H.264 format enumerated with the expected resolutions"
FMT_TXT="$(v4l2-ctl -d "$DEV" --list-formats-ext)"
echo "$FMT_TXT" | sed 's/^/    /'
if echo "$FMT_TXT" | grep -q "'H264'"; then pass "H264 format present"; else fail "no H264 format"; fi
if echo "$FMT_TXT" | grep -q "3840x1920";   then pass "4K size present"; else fail "no 3840x1920"; fi
if echo "$FMT_TXT" | grep -q "1920x960";    then pass "2K size present"; else fail "no 1920x960"; fi

bar "capture 30 frames from the kernel (no GStreamer involved)"
OUT="$(mktemp -t theta-XXXX.h264)"
trap 'rm -f "$OUT"' EXIT
if v4l2-ctl -d "$DEV" \
      --set-fmt-video=width=1920,height=960,pixelformat=H264 \
      --stream-mmap --stream-count=30 --stream-to="$OUT" >/dev/null 2>&1; then
    size=$(stat -c%s "$OUT")
    if (( size > 100000 )); then
        pass "captured $size bytes in 30 frames"
    else
        fail "captured only $size bytes (expected > 100 KB for 30 frames of 2K H.264)"
    fi
else
    fail "v4l2-ctl --stream-mmap failed"
fi

bar "summary"
echo "  pass: $PASS"
echo "  fail: $FAIL"
exit $(( FAIL > 0 ? 1 : 0 ))
