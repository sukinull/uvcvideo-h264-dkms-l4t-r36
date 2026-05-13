# Contributing

Patches welcome. Two things to know.

## The patches in `src/patches/` are the source of truth

If you need to tweak the kernel-side changes, **edit the edit specs in
`dev/generate-patches.py`** and re-run it:

```bash
python3 dev/generate-patches.py
git add src/patches/
git commit -m 'patches: <what changed>'
```

Don't hand-edit `src/patches/*.patch`. The generator keeps the four
patches consistent with each other (line numbers, hunk contexts) and
emits proper kernel-style commit-message headers. Hand-editing is fine
for *one* patch in isolation, but the moment you change patch N, all
patches > N drift, and you'll be chasing hunk offsets.

## Running the test locally

```bash
make install     # build + install via DKMS
make test        # runs tests/test-theta-v.sh
```

The test needs a real THETA V plugged in (Live UVC mode). There's no
mock — the whole point of this project is that real hardware works, so
we test against real hardware.

## What to fix vs. defer

A few classes of contribution that would be welcome:

- **More UVC 1.5 H.264 cameras tested.** If you have a Logitech BRIO,
  Microsoft LifeCam Studio with H.264 firmware, or similar, run
  `make test` and add the camera to the test's `THETA_PIDS` list.
  Open an issue with `lsusb -v` output and the test result.
- **L4T base-source location updates.** If a future JetPack moves
  `/usr/src/kernel/kernel-jammy-src/` somewhere new, update the
  `UVC_CANDIDATES` array in `src/prepare.sh`.
- **Improved diagnostics in `prepare.sh`** when the patches don't
  apply against a newer L4T uvc source (e.g., NVIDIA backports an
  upstream change that drifts our anchors).

A few classes that are deferred — please don't open PRs for these
without discussing first:

- **Dynamic H.264 control negotiation.** See
  [`docs/UPSTREAMING.md`](docs/UPSTREAMING.md). This is the right
  long-term direction, but it's a much bigger project than a DKMS
  fixup and belongs in mainline.
- **Vendor-quirk additions.** This project is the H.264 descriptor
  parser. Per-vendor quirks should land upstream in
  `drivers/media/usb/uvc/uvc_driver.c`, not here.
- **Userspace tooling.** A `theta-capture` CLI or a ROS node is a
  great idea, just not in this repo. This repo is *just* the kernel
  module.

## A note on authorship

The initial commit of this repository was authored by an AI (Anthropic's
Claude), and the commit metadata reflects that — author and committer
are both `Claude <noreply@anthropic.com>`. See [`DISCLAIMER.md`](DISCLAIMER.md)
for the full provenance statement.

When **you** contribute, your commits should be authored by **you**,
under your real identity. Configure git accordingly:

```bash
git config user.name  "Your Name"
git config user.email "you@example.com"
```

## DCO

By submitting a patch you agree to the
[Developer Certificate of Origin](https://developercertificate.org/).
In practice that means a `Signed-off-by: Your Name <you@example.com>`
trailer on every commit message — `git commit -s` adds it for you.

Note that the existing AI-authored commits in this repo carry
`Signed-off-by: Claude <noreply@anthropic.com>` lines for traceability,
but an AI cannot meaningfully sign the DCO ("I certify the contribution
was created in whole or in part by me…"). If someone wants to take
this work to linux-media or another upstream, the patches will need
to be re-authored under a human's sign-off — likely after re-reviewing,
rewriting where appropriate, and re-testing.
