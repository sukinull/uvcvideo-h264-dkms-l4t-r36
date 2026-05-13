# Disclaimer: AI-generated kernel module

## TL;DR

Every line of C in `src/patches/` and every shell / Python script in this
repository was written by **Anthropic's Claude** (a large language
model), not by a human author. The human who commissioned and published
the project tested it on one piece of hardware. **You are the next
reviewer.** Read the patches before you install. Use at your own risk.

## What "AI-generated" actually means here

- The four kernel-style patches under `src/patches/` were composed by
  the AI: it picked the descriptor field offsets, designed the parsing
  branches, and chose how to wire the new subtypes into the existing
  switch statements.
- The generator (`dev/generate-patches.py`), the DKMS scaffolding
  (`dkms.conf`, `src/prepare.sh`, `install.sh`, `uninstall.sh`), the
  udev rule, the test script, and all documentation prose are likewise
  AI-written.
- The git author of every commit is `Claude <noreply@anthropic.com>`
  to make this provenance unambiguous.
- The human role was: state the problem, share `lsusb`/`dmesg` output,
  run install commands, paste error output, decide direction at branch
  points, and approve publication.

## What was actually tested

A single configuration:

- Jetson Orin Nano developer kit
- L4T R36.4.4 (NVIDIA package
  `nvidia-l4t-kernel-headers 5.15.148-tegra-36.4.4-20250616085344`)
- Kernel 5.15.148-tegra, vanilla upstream `linux-5.15.y` uvc source
- Ricoh THETA V firmware 3.x, Live UVC mode, USB-3 port
- `tests/test-theta-v.sh` passes with 9/9 green checks
- 30-frame `v4l2-ctl --stream-mmap` capture at 1920×960
- GStreamer pipeline `v4l2src → h264parse → nvv4l2decoder → fakesink`
  runs at ~29.97 fps

That is the entire validation surface. **Nothing else was tested.** In
particular:

- No other camera was tested (Logitech BRIO, Microsoft LifeCam H.264
  models, etc.) — the patches *might* work for them but might not.
- No other Jetson kernel revision was tested (R36.4.7 is current; we
  built against R36.4.4).
- No non-Jetson 5.15.y kernel was tested (Ubuntu, RPi OS, Debian).
- No long-running stability tests, no concurrent multi-camera
  workloads, no suspend/resume cycles, no USB-hub edge cases.
- No security or fuzzing pass over the new descriptor parser. A
  malformed `VS_FORMAT_H264` or `VS_FRAME_H264` descriptor from a
  hostile USB device could trigger out-of-bounds reads in the
  parsing branches added by this patch series. The bounds checks
  (`buflen < 52`, `buflen < 44 + 4*n`) are intended to prevent that
  but have not been independently verified.

## What this means for your system

`uvcvideo` is a kernel module that binds to **all** UVC-class USB
devices on your machine — webcams, USB capture devices, dashcams,
videoconferencing peripherals. Replacing it (which is what this DKMS
package does) means a bug in our patches can affect any of those, not
just the THETA you wanted to enable. The risk profile to consider:

| Failure mode                                  | Blast radius                       |
| --------------------------------------------- | ---------------------------------- |
| Parser bug for an unrelated UVC 1.5 camera    | That camera fails to enumerate     |
| Memory corruption / OOB read in new branches  | Kernel panic, possible LPE         |
| Buffer-sizing mistake in H.264 frame path     | Capture corruption, possible OOM   |

The standard Linux ring buffer + serial console + `journalctl --boot=-1`
will show you what happened if something fails after install. The
`uninstall.sh` script reverts to the stock NVIDIA `uvcvideo.ko` cleanly
without reinstalling any NVIDIA package.

## Before you install

1. **Read the patches.** `src/patches/*.patch` is ~150 LOC total. The
   parser changes are in patches 2 and 3; patch 4 wires them in; patch
   1 is just `#define`s. `docs/DESCRIPTORS.md` documents every byte
   offset the parser reads, so you can cross-check against the
   UVC 1.5 spec.
2. **Run `make build-local` first** if you want to confirm it
   compiles on your kernel without touching `/lib/modules/`. That step
   alone surfaces most build-time problems without committing to
   loading the module.
3. **Have an out-of-band recovery plan** if this is a remote machine.
   If the patched module panics on boot (it shouldn't — `uvcvideo` is
   not loaded automatically unless a UVC device is plugged in — but
   "shouldn't" is not "won't"), you may need physical or serial-console
   access to recover. `sudo dkms remove uvcvideo-h264-l4t-r36/0.1.0`
   from a recovery shell, or boot a previous kernel from GRUB if one
   is available.

## Licence and liability

GPL-2.0-only (mandatory — derivative work of GPL-2.0 kernel source).
That licence's standard liability terms apply:

> THIS PROGRAM IS DISTRIBUTED IN THE HOPE THAT IT WILL BE USEFUL, BUT
> WITHOUT ANY WARRANTY; without even the implied warranty of
> MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

Specifically:

- Neither the human publisher nor Anthropic warrants that this code
  is fit for any purpose.
- An AI cannot sign the kernel Developer Certificate of Origin
  ("I certify that the contribution was created by me…") in good
  faith. If someone wants to take these patches to linux-media, they
  will need to take human authorship (rewrite, review, and sign
  themselves), not forward the AI commits.
- If this module damages your data, your hardware, your career, or
  your standing with USB-IF, the answer is the GPL's: tough luck. Use
  at your own risk.

## Why publish AI-generated code at all?

Because the alternative for THETA-on-Jetson users today is "rebuild
the L4T kernel from source after manually patching it, or live with
libuvc-theta forever." Neither of those is great. An AI-written,
clearly labelled, easy-to-uninstall DKMS package that closes the gap
is a useful tier between "nothing works" and "an upstream maintainer
takes 12 months to land the proper solution."

The labelling matters because the alternative — claiming human
authorship for AI work — would be dishonest and would short-circuit
your judgement about how much to trust the code. The disclaimer above
is the project's way of saying: trust *yourself*, not the author.
