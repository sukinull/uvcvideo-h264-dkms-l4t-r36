#!/usr/bin/env bash
# examples/preview.sh — live preview of the Ricoh THETA V via the patched
# uvcvideo + V4L2. The point of the demo: prove that the kernel module
# from this repo gives you a real /dev/videoX that any V4L2 pipeline can
# consume.
#
# Usage:
#   ./preview.sh                # auto: 4K, picks sink by environment
#   ./preview.sh 2K
#   ./preview.sh 4K nv3dsink
#   ./preview.sh 2K fakesink    # decode sanity test, prints FPS
#   ./preview.sh 4K nveglglessink
#   DEVICE=/dev/video1 ./preview.sh 2K
#
# Caps subtlety worth remembering: don't pin the framerate fraction.
# v4l2src offers `2997/100`; the literal kernel value is `30000/1001`.
# Both equal 29.97 fps but are not the same fraction, so caps negotiation
# fails if you pin one and v4l2src offers the other. We omit framerate.

set -euo pipefail

MODE="${1:-4K}"
SINK="${2:-auto}"
DEVICE="${DEVICE:-}"

case "$MODE" in
    2K) W=1920; H=960  ;;
    4K) W=3840; H=1920 ;;
    *)  echo "usage: $0 [2K|4K] [sink]" >&2; exit 2 ;;
esac

# Auto-discover the THETA's V4L2 node if DEVICE wasn't set.
if [[ -z "$DEVICE" ]]; then
    if [[ -e /dev/theta-v ]]; then
        DEVICE=/dev/theta-v
    elif [[ -e /dev/theta-z1 ]]; then
        DEVICE=/dev/theta-z1
    elif [[ -e /dev/theta-x ]]; then
        DEVICE=/dev/theta-x
    elif command -v v4l2-ctl >/dev/null; then
        DEVICE="$(v4l2-ctl --list-devices 2>/dev/null | \
                  awk '/RICOH/{flag=1; next} flag && /\/dev\/video/{print $1; exit}')"
    fi
    if [[ -z "$DEVICE" || ! -e "$DEVICE" ]]; then
        cat >&2 <<EOF
[preview] couldn't find the THETA's V4L2 device. Tried:
[preview]   /dev/theta-v, /dev/theta-z1, /dev/theta-x  (udev symlinks)
[preview]   v4l2-ctl --list-devices                    (autodetect)
[preview]
[preview] Check that:
[preview]   - the camera is in LIVE UVC mode (white LIVE indicator on the front)
[preview]   - the patched uvcvideo is loaded: modinfo uvcvideo | grep filename
[preview]   - no udev rule is unbinding uvcvideo: see scripts/disable-conflicting-udev.sh
[preview] Or just override:  DEVICE=/dev/videoN $0 $MODE
EOF
        exit 1
    fi
fi
echo "[preview] device=$DEVICE mode=$MODE"

# Sink selection. nv3dsink/nveglglessink are Jetson HW sinks; on a generic
# Linux box we fall through to xvimagesink / autovideosink.
have() { gst-inspect-1.0 "$1" >/dev/null 2>&1; }

if [[ "$SINK" == "auto" ]]; then
    if [[ -n "${SSH_CONNECTION:-}" ]] || [[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
        echo "[preview] no local display detected — using fakesink + FPS overlay."
        echo "[preview] for a real picture: run from a local TTY/X session, or set DISPLAY."
        SINK="fakesink"
    elif have nv3dsink; then
        SINK="nv3dsink"
    elif have autovideosink; then
        SINK="autovideosink"
    else
        SINK="xvimagesink"
    fi
fi

# Decoder selection: use NVDEC on Jetson if available, else x264 SW.
if have nvv4l2decoder; then
    DECODER="nvv4l2decoder"
elif have avdec_h264; then
    DECODER="avdec_h264"
else
    echo "[preview] no usable H.264 decoder found. apt install gstreamer1.0-libav" >&2
    exit 1
fi

case "$SINK" in
    fakesink)
        TAIL='fpsdisplaysink video-sink=fakesink text-overlay=false signal-fps-measurements=true sync=false'
        ;;
    nv3dsink)
        TAIL='nv3dsink sync=false'
        ;;
    nveglglessink)
        TAIL='nvvidconv ! video/x-raw,format=NV12 ! nveglglessink sync=false'
        ;;
    autovideosink|xvimagesink|ximagesink)
        # SW decoder + display sink needs a colour-space step from NV12 to
        # whatever the X sink wants. videoconvert handles it.
        TAIL="videoconvert ! $SINK sync=false"
        ;;
    *)
        TAIL="$SINK sync=false"
        ;;
esac

echo "[preview] decoder=$DECODER sink=$SINK — Ctrl-C to stop"
exec gst-launch-1.0 -e \
    v4l2src device="${DEVICE}" ! \
    "video/x-h264,width=${W},height=${H}" ! \
    h264parse ! \
    ${DECODER} ! \
    ${TAIL}
