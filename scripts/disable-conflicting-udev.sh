#!/usr/bin/env bash
# disable-conflicting-udev.sh — detect and quarantine any udev rule that
# unbinds uvcvideo from the Ricoh THETA.
#
# Such rules are the standard setup for libuvc-theta-based userspace
# streaming. With this DKMS package, they're actively harmful: the patched
# uvcvideo binds, then the rule kicks it off, and /dev/videoN never appears.
#
# Behaviour:
#   * Finds any *.rules under /etc/udev/rules.d or /lib/udev/rules.d that
#     references 05ca:271{2,5,7} AND writes to uvcvideo/unbind.
#   * Moves each one to <name>.disabled-by-uvcvideo-h264-dkms.
#   * Reloads udev and triggers a re-scan so any currently-plugged THETA
#     gets a fresh bind event with no unbind racing it.
#
# uninstall.sh restores them (looks for files with the .disabled-by-…
# suffix and moves them back).

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    exec sudo -- "$0" "$@"
fi

shopt -s nullglob
found=0
for r in /etc/udev/rules.d/*.rules /lib/udev/rules.d/*.rules; do
    [[ -f "$r" ]] || continue
    # Two-step grep: only consider files mentioning 05ca:271x, then check
    # they actually do the unbind dance.
    if grep -lE '05ca.*(2712|2715|2717)' "$r" >/dev/null 2>&1 \
        && grep -lE 'uvcvideo/unbind' "$r" >/dev/null 2>&1; then
        echo "[udev] disabling conflicting rule: $r"
        mv "$r" "${r}.disabled-by-uvcvideo-h264-dkms"
        found=1
    fi
done
shopt -u nullglob

if [[ $found -eq 1 ]]; then
    udevadm control --reload-rules
    udevadm trigger
    echo "[udev] reloaded. Replug the THETA to be sure."
else
    echo "[udev] no conflicting rules found."
fi
