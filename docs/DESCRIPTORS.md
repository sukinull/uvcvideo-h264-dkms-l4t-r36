# UVC 1.5 H.264 descriptor layouts, byte by byte

Reverse-engineered from the actual descriptor bytes a Ricoh THETA V
emits in Live UVC mode, cross-checked against the USB-IF UVC 1.5
specification §3.9.2. Useful when reviewing
[`../src/patches/0002`](../src/patches/) and
[`../src/patches/0003`](../src/patches/).

## `VS_FORMAT_H264` (subtype 0x13) — §3.9.2.1

Total `bLength` = **52** for the THETA V (matches the spec's minimum).

| Offset | Bytes | Field                                          | THETA V value |
| -----: | ----- | ---------------------------------------------- | ------------- |
|      0 | 1     | `bLength`                                      | 0x34 = 52     |
|      1 | 1     | `bDescriptorType`                              | 0x24 (CS_INTERFACE) |
|      2 | 1     | `bDescriptorSubType`                           | 0x13 (VS_FORMAT_H264) |
|      3 | 1     | `bFormatIndex`                                 | 0x01          |
|      4 | 1     | `bNumFrameDescriptors`                         | 0x02          |
|      5 | 1     | `bDefaultFrameIndex`                           | 0x01          |
|      6 | 1     | `bMaxCodecConfigDelay`                         | 0x04          |
|      7 | 1     | `bmSupportedSliceModes`                        | 0x00          |
|      8 | 1     | `bmSupportedSyncFrameTypes`                    | 0x76          |
|      9 | 1     | `bResolutionScaling`                           | 0x00          |
|     10 | 1     | *reserved*                                     | 0x00          |
|     11 | 1     | `bmSupportedRateControlModes`                  | 0x02          |
|     12 | 2     | `wMaxMBperSecOneResolutionNoScalability`       | LE16 0x03cc   |
|     14 | 2     | `wMaxMBperSecTwoResolutionsNoScalability`      |               |
|     16 | 2     | `wMaxMBperSecThreeResolutionsNoScalability`    |               |
|     18 | 2     | `wMaxMBperSecFourResolutionsNoScalability`     |               |
|     20 | 2     | `wMaxMBperSecOneResolutionTemporalScalability` |               |
|    ... | ...   | (more MB/s caps fields)                        |               |
|     51 | 1     | end                                            |               |

What the patch actually uses from this descriptor: **only the bLength
sanity check**. Everything after `bDescriptorSubType` is informational
for advanced H.264 control negotiation, which we intentionally do not
expose to userspace in this patch.

## `VS_FRAME_H264` (subtype 0x14) — §3.9.2.2

`bLength` = **44 + 4·N** where N is `bNumFrameIntervals`. For the
THETA V's 4K frame, N = 1, so `bLength` = 48.

| Offset | Bytes | Field                       | THETA V 4K value             |
| -----: | ----- | --------------------------- | ---------------------------- |
|      0 | 1     | `bLength`                   | 0x30 = 48                    |
|      1 | 1     | `bDescriptorType`           | 0x24 (CS_INTERFACE)          |
|      2 | 1     | `bDescriptorSubType`        | 0x14 (VS_FRAME_H264)         |
|  **3** | 1     | **`bFrameIndex`**           | 0x01                         |
|  **4** | 2     | **`wWidth`**                | LE16 0x0F00 = **3840**       |
|  **6** | 2     | **`wHeight`**               | LE16 0x0780 = **1920**       |
|      8 | 2     | `wSARwidth`                 | 0x0001                       |
|     10 | 2     | `wSARheight`                | 0x0001                       |
|     12 | 2     | `wProfile`                  | 0x4240 (profile_idc=66=baseline, constraint flags 0x40) |
|     14 | 1     | `bLevelIDC`                 | 0x33 = 51 → H.264 Level 5.1  |
|     15 | 2     | `wConstrainedToolset`       | 0x0000                       |
|     17 | 4     | `bmSupportedUsages`         | LE32 0x00070001              |
|     21 | 2     | `bmCapabilities`            | LE16 0x0025                  |
|     23 | 4     | `bmSVCCapabilities`         | 0                            |
|     27 | 4     | `bmMVCCapabilities`         | 0                            |
| **31** | 4     | **`dwMinBitRate`**          | LE32 0x000927C0 = **600 000** bps |
| **35** | 4     | **`dwMaxBitRate`**          | LE32 0x0E4E1C00 ≈ 239 928 320 bps |
| **39** | 4     | **`dwDefaultFrameInterval`**| LE32 0x00051763 = 333 667 (×100 ns) = 33.3667 ms → **29.97 fps** |
| **43** | 1     | **`bNumFrameIntervals`**    | 0x01                         |
| **44** | 4·N   | **`dwFrameInterval[N]`**    | LE32 0x00051763 = 333 667 (×100 ns) → **29.97 fps** |

Bold rows are the fields the patch actually consumes. The H.264 layout
diverges from the UNCOMPRESSED/MJPEG/FRAME_BASED layouts after byte 7
(`wHeight`), which is why patch 0003 introduces a separate branch in
the frame-descriptor parser rather than reusing the existing offsets.

The THETA V's second frame (2K mode) has identical structure with
`wWidth=0x0780=1920`, `wHeight=0x03C0=960`.

## Sanity-check derivation: 29.97 fps

`dwDefaultFrameInterval = 333667` in units of 100 ns.

```
333667 × 100 ns = 33 366 700 ns
              = 0.033 3667 s
              = 1 / 29.970 029 970… fps
```

`v4l2-ctl --list-formats-ext` reports this as `0.033s (29.970 fps)`,
which matches.

Subtle point on the V4L2 framerate fraction (caught while testing
GStreamer pipelines): libv4l simplifies the interval to a `2997/100`
fraction rather than the literal `30000/1001`. Both are correct
representations of 29.97 fps, but they're not the same fraction. If
you pin `framerate=30000/1001` in a `v4l2src` caps filter, negotiation
will fail with "not-negotiated". Pin `2997/100` or omit the framerate.
