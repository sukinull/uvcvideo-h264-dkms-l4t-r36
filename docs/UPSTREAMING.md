# Upstreaming status and scope

## Current state

Out-of-tree DKMS only. Not posted to linux-media.

## Why not upstream yet

The patch series deliberately implements only the **minimum** needed to
make a fixed-resolution, fixed-framerate UVC 1.5 H.264 camera (the
Ricoh THETA V is the canonical example) work as a regular V4L2 device.
It does **not** address:

1. **Dynamic H.264 stream-config controls.** UVC 1.5 §3.9 defines runtime
   probe controls for slice mode, rate-control mode, sync-frame
   requests, level switching, scalability, etc. A full implementation
   needs to expose these via V4L2 controls. Most UVC 1.5 H.264 cameras
   need at least some of this to reconfigure on the fly. The THETA V
   does not, so we skip it.
2. **Isochronous transfer paths.** Tested only against bulk H.264. UVC
   permits both transport modes; isoc would need additional buffer
   sizing and PTS handling for muxed payloads.
3. **Multiplexed payloads.** UVC 1.5 H.264 supports interleaving H.264
   slices with auxiliary streams (e.g., metadata or stills) in a single
   payload. The THETA V doesn't use this; the driver path here doesn't
   either.
4. **UAPI integration.** The new `VS_FORMAT_H264` / `VS_FRAME_H264`
   constants are defined inside `uvcvideo.h` rather than
   `include/uapi/linux/usb/video.h`. For an upstream submission those
   should move to UAPI.

Past attempts to upstream H.264 payload support (Laurent Pinchart on
linux-media, ~2017–2019) stalled on points 1 and 3 — reviewers wanted a
complete UVC 1.5 H.264 implementation, not a "make the THETA work" cut.
Submitting this series as-is would get the same reception.

## When upstreaming makes sense

- When someone has time to design + implement the V4L2-control mapping
  for the dynamic H.264 probe controls. This is non-trivial: there's no
  clean precedent in V4L2 for negotiating slice mode / SVC layers /
  multi-layer rate control through standard controls.
- Or when a real UAPI extension proposal goes out separately and lands,
  then this series can be rebased on top with `VS_FORMAT_H264` moved to
  UAPI.

Until then, the right home for this patch is exactly where it is:
out-of-tree DKMS that closes the gap for a real, common use-case
(THETA V on Jetson) without breaking anything.

## What an upstream submission would need before posting

If/when someone does want to take this to linux-media:

- [ ] Run `scripts/checkpatch.pl` from the kernel tree on each
      `src/patches/*.patch`. Expect comments about long lines, comment
      style, and possibly the `case` ordering. Fix everything except
      checkpatch's `--strict` opinions.
- [ ] Add the two new subtypes to `include/uapi/linux/usb/video.h` as a
      separate first patch.
- [ ] Rewrite patch 2 to import the UAPI define rather than carry a
      local one.
- [ ] Add an `lsusb` userspace patch (linux-usb/usbutils) to print the
      H.264 descriptors human-readably, so reviewers can verify by
      inspection.
- [ ] Write a cover letter that calls out the scope limitations
      explicitly (the four points above). Pre-empt the "but what about
      slice mode" objection by saying it's deferred.
- [ ] CC the maintainers (`git log --no-merges drivers/media/usb/uvc/ |
      head -200`) and the linux-media list.

## Mailing-list etiquette reminders

- `From:` and `Signed-off-by:` must match. Don't post under an alias.
- Use plain text. No HTML, no signatures longer than 4 lines.
- Reply inline, trim quoted text. linux-media lurkers will judge you.
- Don't top-post. Don't @-mention people who haven't subscribed.
- Don't reply "ping?" within a week of posting; uvcvideo has one
  maintainer, and he gets to it on his own clock.
