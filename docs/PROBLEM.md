# Why `uvcvideo` doesn't create `/dev/videoX` for the Ricoh THETA V

This is the root-cause analysis that motivates the patch series under
[`../src/patches/`](../src/patches/).

## Symptom

Plugging a Ricoh THETA V in Live UVC mode into a Jetson Orin Nano (L4T
36.4.4, kernel 5.15.148-tegra) produces these dmesg lines:

```
usb 1-4.4: Found UVC 1.50 device RICOH THETA V (05ca:2712)
usb 1-4.4: No streaming interface found for terminal 3.
input: RICOH THETA V: ... /devices/.../1-4.4:1.1/input/inputN
usbcore: registered new interface driver uvcvideo
```

…and no `/dev/video*` is created. The same descriptor stream works
under Windows (Microsoft's `usbvideo.sys`) and on a Mac.

## What lsusb sees

`lsusb -v -d 05ca:2712` on the VideoStreaming interface (interface 2):

```
VideoStreaming Interface Descriptor:
  bDescriptorSubtype   1   (INPUT_HEADER)
  bDescriptorSubtype  19   Invalid desc subtype: 01 02 01 04 ...
  bDescriptorSubtype  20   Invalid desc subtype: 01 00 0f 80 07 ...
  bDescriptorSubtype  20   Invalid desc subtype: 02 80 07 c0 03 ...
  bDescriptorSubtype  13   (COLORFORMAT)
```

`lsusb` calls subtypes 19 and 20 "invalid" because *its userspace
descriptor decoder* doesn't know them. They are perfectly valid UVC 1.5
descriptors:

| Subtype  | UVC 1.5 name      | Section in UVC 1.5 spec |
| -------- | ----------------- | ----------------------- |
| 0x13 (19)| `VS_FORMAT_H264`  | §3.9.2.1                |
| 0x14 (20)| `VS_FRAME_H264`   | §3.9.2.2                |

These were introduced in the UVC 1.5 spec specifically so cameras can
advertise a native H.264 bitstream over USB.

## What the kernel sees

The L4T 5.15-tegra `uvcvideo` (`version: 1.1.1`) only knows the
descriptor subtypes from UVC 1.1 and below:

| Subtype | Defined as              | Handled? |
| ------- | ----------------------- | -------- |
| 0x04/05 | `VS_FORMAT_UNCOMPRESSED` / `VS_FRAME_UNCOMPRESSED` | yes |
| 0x06/07 | `VS_FORMAT_MJPEG` / `VS_FRAME_MJPEG` | yes |
| 0x0A    | `VS_FORMAT_MPEG2TS`     | recognized, not implemented |
| 0x0C    | `VS_FORMAT_DV`          | yes |
| 0x10/11 | `VS_FORMAT_FRAME_BASED` / `VS_FRAME_FRAME_BASED` | yes |
| 0x12    | `VS_FORMAT_STREAM_BASED`| recognized, not implemented |
| **0x13/14** | **`VS_FORMAT_H264` / `VS_FRAME_H264`** | **not in the parser at all** |

The parser is in `uvc_parse_format()` (drivers/media/usb/uvc/uvc_driver.c
in L4T 5.15-tegra, ~line 501). It is a `switch (buffer[2])` over the
descriptor subtype. Subtype 0x13 falls through to `default`, which
prints a debug message and returns `-EINVAL`. So:

1. **VideoControl interface (1)** parses fine. The driver finds three
   entities:
   - 1: `INPUT_TERMINAL` (camera sensor)
   - 2: `PROCESSING_UNIT` (source=1)
   - 3: `OUTPUT_TERMINAL` USB streaming (source=2) ← "terminal 3" in dmesg
2. **VideoStreaming interface (2)** parses the `INPUT_HEADER`, then
   encounters subtype 0x13 → returns `-EINVAL` → no formats registered →
   zero usable formats on this streaming interface.
3. `uvc_scan_chain()` walks back from terminal 3 looking for a streaming
   interface that targets it, finds none, prints **"No streaming
   interface found for terminal 3"**, and aborts the chain.
4. No chain → `video_register_device()` is never called → no
   `/dev/videoX`.

## Even mainline doesn't help

I checked mainline as of v6.13 (`drivers/media/usb/uvc/uvc_driver.c`).
The same `switch` still doesn't handle subtype 0x13 — only the more
generic `VS_FORMAT_FRAME_BASED` (0x10). The THETA V (and other UVC 1.5
H.264 cameras) advertise *only* `VS_FORMAT_H264` (0x13), not the
frame-based form, so a "just upgrade uvcvideo" approach doesn't fix the
issue. The descriptor parser has never been taught the H.264 layout.

That's the gap this DKMS package closes.

## Why Windows works

Microsoft's UVC class driver (`usbvideo.sys`) has supported the UVC 1.5
H.264 payload descriptors since Windows 10. The THETA V looks like an
ordinary webcam to that driver.

## What the patches do

See [`../src/patches/`](../src/patches/) — four kernel-style patches, in
roughly the order a reviewer would want to see them:

1. **0001**: define `UVC_VS_FORMAT_H264 = 0x13` and
   `UVC_VS_FRAME_H264 = 0x14` in `uvcvideo.h` (guarded by `#ifndef`).
2. **0002**: parse the H.264 stream-format descriptor (§3.9.2.1) in
   `uvc_parse_format()`. Maps to `V4L2_PIX_FMT_H264 + COMPRESSED`.
3. **0003**: parse the H.264 frame descriptor (§3.9.2.2). Field offsets
   differ from `UNCOMPRESSED`/`MJPEG`/`FRAME_BASED`.
4. **0004**: count and dispatch the new subtypes in
   `uvc_parse_streaming()`'s discovery loop.

After all four are applied, the THETA V enumerates as `/dev/video0`
with the two formats it advertises: `H264 3840x1920 @ 29.97 fps` and
`H264 1920x960 @ 29.97 fps`.

## References

- USB-IF, *Video Class 1.5 Specification*, §3.9 "H.264 Payload"
  <https://www.usb.org/document-library/video-class-v15-document-set>
- mainline `uvc_driver.c::uvc_parse_format()`
  <https://elixir.bootlin.com/linux/v6.13/source/drivers/media/usb/uvc/uvc_driver.c>
- Ricoh `libuvc-theta` (the userspace workaround everyone uses today)
  <https://github.com/ricohapi/libuvc-theta>
