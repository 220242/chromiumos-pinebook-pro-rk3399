# Plan

What has been done, what is in progress and what could come next. State on
2026-10-14; what works on the laptop, part by part, is in
[HARDWARE.md](HARDWARE.md).

## Done

- **The port builds:** the board overlay goes through `setup_board`,
  `build_packages` and `build_image` in the ChromiumOS SDK (`stable` manifest,
  Chrome 157, kernel 6.6), on a Windows PC with WSL2. Single packages go into
  the last image in minutes with the `patch` stage
  ([build/README.md](../build/README.md)).
- **It boots on the Pinebook Pro** from microSD, through Manjaro's U-Boot
  on the eMMC, to the desktop: display, GPU (Panfrost), keyboard,
  touchpad, lid, power button, Wi-Fi.
- **Login:** Guest and Google accounts, without a TPM; Google sign-in with
  your own API keys from a file on the card or from the Pinebook app.
- **The card is used in full:** STATE grows at boot, leaving 25 GiB for
  Android.
- **The Pinebook app:** monitor, power modes, power and hardware pages,
  overclocking and undervolting.
- **Bring-up tools:** boot logs on EFI-SYSTEM, `sudo pinebook-collect`.

Built and in the image, waiting for a test on the laptop:

- moving the system to the eMMC or an NVMe SSD, with the advanced options
  (tested on disk images);
- Android: the fix for starting its container;
- sound (CRAS sees the speakers, headphones and microphone), Linux
  (Crostini), the webcam with hardware overlays off;
- the card's own U-Boot, for a laptop without a boot loader on the eMMC.

## In progress

- **Hardware video decoding on every boot:** decoding worked on 2026-10-15.
  On some boots Chrome started before the decoder drivers and stayed on the
  CPU; `pinebook-codecs` now loads them first. Waiting for a test.
- **Mesa 26.2.5** instead of 23.3: in the image since 2026-10-15, waiting for a
  test. The previous image is kept as `previous-…bin`.
- **Android:** the ChromiumOS kernel refused LXC's mounts
  ([WAYDROID.md](WAYDROID.md#what-was-checked)). `lxc-7.0.0-r2` fixes that;
  waiting for a test.

- **Speed:** LZ4 instead of zstd for compressed memory, GPU rasterization,
  higher minimum frequencies, unneeded services off, less card I/O and no
  kernel debugging checks ([HARDWARE.md](HARDWARE.md#speed)). Waiting for a
  build and a test.

## Next

Proposed, not decided yet:

1. **Updating without losing data:** write only the system partitions
   (U-Boot, ROOT-A, the boot files on EFI-SYSTEM) to a card or eMMC in use,
   keeping accounts, Linux and Android.
2. **Checks on the laptop:** suspend and resume with the lid, brightness and
   volume keys, sound, Bluetooth pairing, the webcam, Linux.
3. **Moving the system to the eMMC** on the laptop itself, which also ends
   the slow card (about 23 MB/s at SDR50).
4. **USB-C display output:** the kernel driver and its firmware are there,
   but the 6.6 device tree leaves the DisplayPort block (`cdn-dp`) disabled;
   enabling it at boot, the way `boot.scr` already fixes the GPU node, is
   the likely first step.
5. **An image for everyday use:** the test image has the developer tools, a
   known password for `chronos` and SSH. A `dev` or `base` image without them
   would be smaller and safer.

6. **Chrome with ThinLTO:** prepared as one double click
   ([WINDOWS_BUILD.md](WINDOWS_BUILD.md#chrome-with-thinlto-one-double-click)),
   to be started when the PC is free for a day.

Limits of the current kernel, worth knowing before planning:

- **Hardware video encoding** (for video calls): on the RK3399 the 6.6
  kernel's Hantro driver encodes JPEG only, so H.264 or VP8 encoding needs
  driver work.
- **HEVC:** Chrome is built with it, but Chrome decodes HEVC only in
  hardware, and the 6.6 rkvdec driver has H.264 and VP9 only.
