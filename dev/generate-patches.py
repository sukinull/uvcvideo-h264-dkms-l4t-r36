#!/usr/bin/env python3
"""Generate the kernel-style patch series in src/patches/ from a clean copy
of drivers/media/usb/uvc/ in the L4T kernel tree.

The patches are split into four logical, individually-buildable steps:

    0001 — Add UVC 1.5 H.264 descriptor subtype defines.
    0002 — Parse the VS_FORMAT_H264 stream-format descriptor.
    0003 — Parse the VS_FRAME_H264 frame descriptor.
    0004 — Register H.264 descriptors in the streaming-interface scan.

Each patch is a unified diff against the previous stage with a proper
kernel-style commit message header (From/Subject/Date + body + Signed-off-by
placeholder). Together, the series adds /dev/video* support for UVC 1.5
H.264 payload streams (the Ricoh THETA V's Live UVC mode being the canonical
example).

Run from the repo root:

    python3 dev/generate-patches.py [KSRC_UVC_DIR]

KSRC_UVC_DIR defaults to /usr/src/kernel/kernel-jammy-src/drivers/media/usb/uvc
(NVIDIA L4T 36.x). Override if your kernel tree lives elsewhere.

The script is dev-only — end users of the DKMS package never run it; they
get the pre-generated patches under src/patches/.
"""

from __future__ import annotations

import datetime
import pathlib
import shutil
import subprocess
import sys
import tempfile


# ──────────────────────────────────────────────────────────────────────────
# Edit specifications. Each stage is a list of (needle, replacement, label)
# triples applied to (filename -> source-text). Anchors are unique within
# the file at the time of application.

# ── stage 1: defines ─────────────────────────────────────────────────────
STAGE_1 = [
    (
        "uvcvideo.h",
        "/* ------------------------------------------------------------------------\n * GUIDs\n */",
        """/* ------------------------------------------------------------------------
 * UVC 1.5 H.264 Payload descriptor subtypes.
 *
 * The UVC 1.5 spec defines two additional VideoStreaming interface
 * descriptor subtypes for cameras that emit a native H.264 bitstream
 * (§3.9.2). They are not yet exposed in <uapi/linux/usb/video.h>;
 * define them here, guarded so a future UAPI addition won't conflict.
 */
#ifndef UVC_VS_FORMAT_H264
#define UVC_VS_FORMAT_H264\t\t\t\t0x13
#endif
#ifndef UVC_VS_FRAME_H264
#define UVC_VS_FRAME_H264\t\t\t\t0x14
#endif

/* ------------------------------------------------------------------------
 * GUIDs
 */""",
        "uvcvideo.h: add UVC 1.5 H.264 descriptor subtype defines",
    ),
]

# ── stage 2: parse VS_FORMAT_H264 ────────────────────────────────────────
STAGE_2 = [
    (
        "uvc_driver.c",
        """\tcase UVC_VS_FORMAT_MPEG2TS:
\tcase UVC_VS_FORMAT_STREAM_BASED:
\t\t/* Not supported yet. */""",
        """\tcase UVC_VS_FORMAT_H264:
\t\t/* UVC 1.5 H.264 Payload Video Format descriptor (§3.9.2.1).
\t\t * Minimum bLength is 52. We accept the device's negotiated
\t\t * default H.264 configuration as-is; per-stream H.264 controls
\t\t * (slice mode, rate-control, sync frames, ...) are not exposed.
\t\t */
\t\tif (buflen < 52) {
\t\t\tuvc_dbg(dev, DESCR,
\t\t\t\t\"device %d videostreaming interface %d FORMAT H264 error\\n\",
\t\t\t\tdev->udev->devnum,
\t\t\t\talts->desc.bInterfaceNumber);
\t\t\treturn -EINVAL;
\t\t}

\t\tformat->fcc = V4L2_PIX_FMT_H264;
\t\tformat->flags = UVC_FMT_FLAG_COMPRESSED;
\t\tformat->bpp = 0;
\t\tftype = UVC_VS_FRAME_H264;
\t\tbreak;

\tcase UVC_VS_FORMAT_MPEG2TS:
\tcase UVC_VS_FORMAT_STREAM_BASED:
\t\t/* Not supported yet. */""",
        "uvc_driver.c: parse VS_FORMAT_H264 stream-format descriptor",
    ),
]

# ── stage 3: parse VS_FRAME_H264 (field layout differs from UNCOMPRESSED) ─
STAGE_3 = [
    (
        "uvc_driver.c",
        """\t\tframe = &format->frame[format->nframes];
\t\tif (ftype != UVC_VS_FRAME_FRAME_BASED)
\t\t\tn = buflen > 25 ? buffer[25] : 0;
\t\telse
\t\t\tn = buflen > 21 ? buffer[21] : 0;

\t\tn = n ? n : 3;

\t\tif (buflen < 26 + 4*n) {
\t\t\tuvc_dbg(dev, DESCR,
\t\t\t\t\"device %d videostreaming interface %d FRAME error\\n\",
\t\t\t\tdev->udev->devnum,
\t\t\t\talts->desc.bInterfaceNumber);
\t\t\treturn -EINVAL;
\t\t}

\t\tframe->bFrameIndex = buffer[3];
\t\tframe->bmCapabilities = buffer[4];
\t\tframe->wWidth = get_unaligned_le16(&buffer[5])
\t\t\t      * width_multiplier;
\t\tframe->wHeight = get_unaligned_le16(&buffer[7]);
\t\tframe->dwMinBitRate = get_unaligned_le32(&buffer[9]);
\t\tframe->dwMaxBitRate = get_unaligned_le32(&buffer[13]);
\t\tif (ftype != UVC_VS_FRAME_FRAME_BASED) {
\t\t\tframe->dwMaxVideoFrameBufferSize =
\t\t\t\tget_unaligned_le32(&buffer[17]);
\t\t\tframe->dwDefaultFrameInterval =
\t\t\t\tget_unaligned_le32(&buffer[21]);
\t\t\tframe->bFrameIntervalType = buffer[25];
\t\t} else {
\t\t\tframe->dwMaxVideoFrameBufferSize = 0;
\t\t\tframe->dwDefaultFrameInterval =
\t\t\t\tget_unaligned_le32(&buffer[17]);
\t\t\tframe->bFrameIntervalType = buffer[21];
\t\t}
\t\tframe->dwFrameInterval = *intervals;""",
        """\t\tframe = &format->frame[format->nframes];
\t\tif (ftype == UVC_VS_FRAME_H264)
\t\t\tn = buflen > 43 ? buffer[43] : 0;
\t\telse if (ftype != UVC_VS_FRAME_FRAME_BASED)
\t\t\tn = buflen > 25 ? buffer[25] : 0;
\t\telse
\t\t\tn = buflen > 21 ? buffer[21] : 0;

\t\tn = n ? n : 3;

\t\tif (ftype == UVC_VS_FRAME_H264) {
\t\t\tif (buflen < 44 + 4*n) {
\t\t\t\tuvc_dbg(dev, DESCR,
\t\t\t\t\t\"device %d videostreaming interface %d FRAME H264 error\\n\",
\t\t\t\t\tdev->udev->devnum,
\t\t\t\t\talts->desc.bInterfaceNumber);
\t\t\t\treturn -EINVAL;
\t\t\t}
\t\t} else if (buflen < 26 + 4*n) {
\t\t\tuvc_dbg(dev, DESCR,
\t\t\t\t\"device %d videostreaming interface %d FRAME error\\n\",
\t\t\t\tdev->udev->devnum,
\t\t\t\talts->desc.bInterfaceNumber);
\t\t\treturn -EINVAL;
\t\t}

\t\tframe->bFrameIndex = buffer[3];
\t\tif (ftype == UVC_VS_FRAME_H264) {
\t\t\t/* UVC 1.5 H.264 Frame descriptor (§3.9.2.2):
\t\t\t *   bFrameIndex            @ 3   (1 byte)
\t\t\t *   wWidth                 @ 4   (LE16)
\t\t\t *   wHeight                @ 6   (LE16)
\t\t\t *   dwMinBitRate           @ 31  (LE32)
\t\t\t *   dwMaxBitRate           @ 35  (LE32)
\t\t\t *   dwDefaultFrameInterval @ 39  (LE32, 100 ns)
\t\t\t *   bNumFrameIntervals     @ 43
\t\t\t *   dwFrameInterval[]      @ 44
\t\t\t */
\t\t\tframe->bmCapabilities = 0;
\t\t\tframe->wWidth = get_unaligned_le16(&buffer[4])
\t\t\t\t      * width_multiplier;
\t\t\tframe->wHeight = get_unaligned_le16(&buffer[6]);
\t\t\tframe->dwMinBitRate = get_unaligned_le32(&buffer[31]);
\t\t\tframe->dwMaxBitRate = get_unaligned_le32(&buffer[35]);
\t\t\tframe->dwMaxVideoFrameBufferSize = 0;
\t\t\tframe->dwDefaultFrameInterval =
\t\t\t\tget_unaligned_le32(&buffer[39]);
\t\t\tframe->bFrameIntervalType = buffer[43];
\t\t} else {
\t\t\tframe->bmCapabilities = buffer[4];
\t\t\tframe->wWidth = get_unaligned_le16(&buffer[5])
\t\t\t\t      * width_multiplier;
\t\t\tframe->wHeight = get_unaligned_le16(&buffer[7]);
\t\t\tframe->dwMinBitRate = get_unaligned_le32(&buffer[9]);
\t\t\tframe->dwMaxBitRate = get_unaligned_le32(&buffer[13]);
\t\t\tif (ftype != UVC_VS_FRAME_FRAME_BASED) {
\t\t\t\tframe->dwMaxVideoFrameBufferSize =
\t\t\t\t\tget_unaligned_le32(&buffer[17]);
\t\t\t\tframe->dwDefaultFrameInterval =
\t\t\t\t\tget_unaligned_le32(&buffer[21]);
\t\t\t\tframe->bFrameIntervalType = buffer[25];
\t\t\t} else {
\t\t\t\tframe->dwMaxVideoFrameBufferSize = 0;
\t\t\t\tframe->dwDefaultFrameInterval =
\t\t\t\t\tget_unaligned_le32(&buffer[17]);
\t\t\t\tframe->bFrameIntervalType = buffer[21];
\t\t\t}
\t\t}
\t\tframe->dwFrameInterval = *intervals;""",
        "uvc_driver.c: parse VS_FRAME_H264 frame descriptor",
    ),
    (
        "uvc_driver.c",
        """\t\tfor (i = 0; i < n; ++i) {
\t\t\tinterval = get_unaligned_le32(&buffer[26+4*i]);
\t\t\t*(*intervals)++ = interval ? interval : 1;
\t\t}""",
        """\t\t{
\t\t\tunsigned int ioff = (ftype == UVC_VS_FRAME_H264) ? 44 : 26;

\t\t\tfor (i = 0; i < n; ++i) {
\t\t\t\tinterval = get_unaligned_le32(&buffer[ioff + 4*i]);
\t\t\t\t*(*intervals)++ = interval ? interval : 1;
\t\t\t}
\t\t}""",
        "uvc_driver.c: pick correct dwFrameInterval[] offset for H.264",
    ),
]

# ── stage 4: register H.264 descriptors in the streaming-interface scan ──
STAGE_4 = [
    (
        "uvc_driver.c",
        """\t\tcase UVC_VS_FORMAT_UNCOMPRESSED:
\t\tcase UVC_VS_FORMAT_MJPEG:
\t\tcase UVC_VS_FORMAT_FRAME_BASED:
\t\t\tnformats++;
\t\t\tbreak;""",
        """\t\tcase UVC_VS_FORMAT_UNCOMPRESSED:
\t\tcase UVC_VS_FORMAT_MJPEG:
\t\tcase UVC_VS_FORMAT_FRAME_BASED:
\t\tcase UVC_VS_FORMAT_H264:
\t\t\tnformats++;
\t\t\tbreak;""",
        "uvc_driver.c: count VS_FORMAT_H264 descriptors during scan",
    ),
    (
        "uvc_driver.c",
        """\t\tcase UVC_VS_FRAME_FRAME_BASED:
\t\t\tnframes++;
\t\t\tif (_buflen > 21)
\t\t\t\tnintervals += _buffer[21] ? _buffer[21] : 3;
\t\t\tbreak;
\t\t}""",
        """\t\tcase UVC_VS_FRAME_FRAME_BASED:
\t\t\tnframes++;
\t\t\tif (_buflen > 21)
\t\t\t\tnintervals += _buffer[21] ? _buffer[21] : 3;
\t\t\tbreak;

\t\tcase UVC_VS_FRAME_H264:
\t\t\tnframes++;
\t\t\tif (_buflen > 43)
\t\t\t\tnintervals += _buffer[43] ? _buffer[43] : 1;
\t\t\tbreak;
\t\t}""",
        "uvc_driver.c: count VS_FRAME_H264 descriptors during scan",
    ),
    (
        "uvc_driver.c",
        """\t\tcase UVC_VS_FORMAT_UNCOMPRESSED:
\t\tcase UVC_VS_FORMAT_MJPEG:
\t\tcase UVC_VS_FORMAT_DV:
\t\tcase UVC_VS_FORMAT_FRAME_BASED:
\t\t\tformat->frame = frame;""",
        """\t\tcase UVC_VS_FORMAT_UNCOMPRESSED:
\t\tcase UVC_VS_FORMAT_MJPEG:
\t\tcase UVC_VS_FORMAT_DV:
\t\tcase UVC_VS_FORMAT_FRAME_BASED:
\t\tcase UVC_VS_FORMAT_H264:
\t\t\tformat->frame = frame;""",
        "uvc_driver.c: dispatch VS_FORMAT_H264 to uvc_parse_format()",
    ),
]

STAGES = [
    {
        "n": 1,
        "subject": "uvcvideo: add UVC 1.5 H.264 descriptor subtype defines",
        "filename": "0001-uvcvideo-add-UVC-1.5-H.264-descriptor-subtype-define.patch",
        "body": (
            "The UVC 1.5 specification (§3.9.2) defines two additional\n"
            "VideoStreaming interface descriptor subtypes for cameras whose\n"
            "payload is a native H.264 bitstream:\n"
            "\n"
            "  VS_FORMAT_H264  = 0x13   (stream format descriptor)\n"
            "  VS_FRAME_H264   = 0x14   (per-resolution frame descriptor)\n"
            "\n"
            "These are not yet exposed in <uapi/linux/usb/video.h>. Add them\n"
            "as private defines in uvcvideo.h, guarded so a future UAPI\n"
            "addition will not conflict. No functional change.\n"
        ),
        "edits": STAGE_1,
    },
    {
        "n": 2,
        "subject": "uvcvideo: parse the VS_FORMAT_H264 stream-format descriptor",
        "filename": "0002-uvcvideo-parse-VS_FORMAT_H264-stream-format-descrip.patch",
        "body": (
            "Recognise the UVC 1.5 H.264 Payload Video Format descriptor\n"
            "(§3.9.2.1) in uvc_parse_format() and map it to\n"
            "V4L2_PIX_FMT_H264 with UVC_FMT_FLAG_COMPRESSED.\n"
            "\n"
            "The device's negotiated default H.264 configuration is used\n"
            "as-is; per-stream H.264 controls (bmSupportedSliceModes,\n"
            "bmSupportedRateControlModes, sync frames, ...) are not\n"
            "currently exposed to userspace. For cameras that advertise a\n"
            "small fixed set of (width, height, framerate) tuples — such\n"
            "as the Ricoh THETA V's 4K/2K Live UVC mode — this is enough\n"
            "to produce a working /dev/videoX.\n"
            "\n"
            "The frame-descriptor parser still has to learn the H.264 frame\n"
            "layout; that is patch 3/4 of this series. Until both land, an\n"
            "H.264 streaming interface will be parsed but produce zero\n"
            "frame descriptors.\n"
        ),
        "edits": STAGE_2,
    },
    {
        "n": 3,
        "subject": "uvcvideo: parse the VS_FRAME_H264 frame descriptor",
        "filename": "0003-uvcvideo-parse-VS_FRAME_H264-frame-descriptor.patch",
        "body": (
            "The UVC 1.5 H.264 Frame descriptor (§3.9.2.2) uses a\n"
            "different field layout from the UNCOMPRESSED / MJPEG / DV /\n"
            "FRAME_BASED frame descriptors that uvcvideo already handles:\n"
            "\n"
            "  bFrameIndex            @  3 (1)\n"
            "  wWidth                 @  4 (LE16)\n"
            "  wHeight                @  6 (LE16)\n"
            "  dwMinBitRate           @ 31 (LE32)\n"
            "  dwMaxBitRate           @ 35 (LE32)\n"
            "  dwDefaultFrameInterval @ 39 (LE32, 100 ns)\n"
            "  bNumFrameIntervals     @ 43\n"
            "  dwFrameInterval[]      @ 44\n"
            "\n"
            "Extract those fields when ftype == UVC_VS_FRAME_H264, and use\n"
            "buffer offset 44 (rather than 26) when reading the frame\n"
            "interval array.\n"
        ),
        "edits": STAGE_3,
    },
    {
        "n": 4,
        "subject": "uvcvideo: register H.264 descriptors in the streaming scan",
        "filename": "0004-uvcvideo-register-H.264-descriptors-in-streaming-sc.patch",
        "body": (
            "Wire the new H.264 descriptor subtypes into the three switch\n"
            "statements in uvc_parse_streaming() that drive descriptor\n"
            "discovery:\n"
            "\n"
            "  * format-counting pass: count VS_FORMAT_H264 as a format and\n"
            "    VS_FRAME_H264 as a frame (intervals are at byte 43 in the\n"
            "    H.264 frame descriptor).\n"
            "  * format-dispatch pass: route VS_FORMAT_H264 into\n"
            "    uvc_parse_format().\n"
            "\n"
            "After this patch the kernel will create /dev/videoX for a UVC\n"
            "1.5 H.264 camera such as the Ricoh THETA V in Live mode.\n"
        ),
        "edits": STAGE_4,
    },
]

DEFAULT_KSRC = "/usr/src/kernel/kernel-jammy-src/drivers/media/usb/uvc"
TARGET = "drivers/media/usb/uvc"


def apply_stage(workdir: pathlib.Path, edits: list[tuple[str, str, str, str]]) -> None:
    for fname, needle, repl, label in edits:
        path = workdir / TARGET / fname
        text = path.read_text()
        if repl in text:
            print(f"    [{label}] already applied, skipping", file=sys.stderr)
            continue
        count = text.count(needle)
        if count == 0:
            raise SystemExit(f"anchor for '{label}' not found in {path}")
        if count > 1:
            raise SystemExit(f"anchor for '{label}' not unique ({count}) in {path}")
        path.write_text(text.replace(needle, repl, 1))


def write_patch(out_path: pathlib.Path, stage: dict, diff_text: str) -> None:
    date = datetime.datetime.now(datetime.timezone.utc).strftime(
        "%a, %d %b %Y %H:%M:%S %z"
    )
    header = (
        "From 0000000000000000000000000000000000000000 Mon Sep 17 00:00:00 2001\n"
        "From: Claude <noreply@anthropic.com>\n"
        f"Date: {date}\n"
        f"Subject: [PATCH {stage['n']}/4] {stage['subject']}\n"
        "\n"
        f"{stage['body'].rstrip()}\n"
        "\n"
        "Signed-off-by: Claude <noreply@anthropic.com>\n"
        "---\n"
    )
    out_path.write_text(header + diff_text)


def main() -> int:
    ksrc = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_KSRC).resolve()
    if not (ksrc / "uvc_driver.c").is_file():
        print(f"error: no uvc_driver.c under {ksrc}", file=sys.stderr)
        return 1

    repo_root = pathlib.Path(__file__).resolve().parent.parent
    out_dir = repo_root / "src" / "patches"
    out_dir.mkdir(parents=True, exist_ok=True)

    # Wipe any previously-generated patches so the directory only contains
    # what this run produced.
    for old in out_dir.glob("00*.patch"):
        old.unlink()

    with tempfile.TemporaryDirectory(prefix="uvch264-gen-") as tmp:
        tmpp = pathlib.Path(tmp)

        def seed_tree(name: str) -> pathlib.Path:
            d = tmpp / name / TARGET
            d.mkdir(parents=True)
            for f in ksrc.iterdir():
                if f.is_file():
                    shutil.copy(f, d / f.name)
            return tmpp / name

        # stage0 = pristine source.
        seed_tree("stage0")

        for stage in STAGES:
            n = stage["n"]
            prev_root = tmpp / f"stage{n - 1}"
            this_root = seed_tree(f"stage{n}")
            # Carry forward edits from earlier stages so each apply_stage
            # sees the cumulative source it expects to match against.
            shutil.rmtree(this_root)
            shutil.copytree(prev_root, this_root)

            apply_stage(this_root, stage["edits"])

            diff = subprocess.run(
                ["diff", "-uN", "-r",
                 str(prev_root / TARGET), str(this_root / TARGET)],
                capture_output=True, text=True,
            )
            if diff.returncode not in (0, 1):
                print(diff.stderr, file=sys.stderr)
                return 1

            # Rewrite the diff header paths to a/ b/ form so `patch -p1` applies.
            # Drop the "diff -uN -r /abs/path/A /abs/path/B" header line that
            # `diff -r` emits between files — `patch` tries to use those absolute
            # paths and fails. The "--- a/..."/"+++ b/..." pair below is enough.
            rewritten: list[str] = []
            for line in diff.stdout.splitlines(keepends=True):
                if line.startswith("diff "):
                    continue
                if line.startswith("--- "):
                    fname = pathlib.Path(line.split()[1]).name
                    rewritten.append(f"--- a/{TARGET}/{fname}\n")
                elif line.startswith("+++ "):
                    fname = pathlib.Path(line.split()[1]).name
                    rewritten.append(f"+++ b/{TARGET}/{fname}\n")
                else:
                    rewritten.append(line)

            write_patch(out_dir / stage["filename"], stage, "".join(rewritten))
            print(f"  wrote src/patches/{stage['filename']}")

    print(f"\nDone. {len(STAGES)} patches under {out_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
