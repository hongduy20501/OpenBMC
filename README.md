# meta-openbmc-x86

A Yocto layer that builds OpenBMC for generic x86-64 hardware as a `bzImage` plus a `cpio.gz`
initrd, to be netbooted into RAM. Machine: `openbmc-x86`. Pinned OpenBMC revision: `OPENBMC_REV`.

Limits: the whole system runs from RAM, so all state is lost on reboot. The login is the
OpenBMC default `root` / `0penBmc`. Use an isolated network segment or a direct cable only.

## Test status

Nothing that needs a build, QEMU or hardware has been run. Only the static check ran, in the
environment that wrote this layer.

| Script | Runs on | Status |
| --- | --- | --- |
| `tests/static-check.sh` | any host with `shellcheck` | run here |
| `tests/check-machine.sh` | build host, after `. setup openbmc-x86` | not run here |
| `tests/qemu-smoke.sh` | build host, needs QEMU | not run here |
| `tests/pxe-serve-check.sh` | root, needs netns and `dnsmasq-base` | not run here |
| `tests/qemu-pxe-smoke.sh` | root, needs QEMU, OVMF, iPXE | not run here |
| Real hardware boot | owner | not run here |

Unverified until `check-machine.sh` runs: `KMACHINE:openbmc-x86 = "common-pc-64"`, and that
`obmc-phosphor-image` builds for a machine without the `obmc-bsp-common.inc` flash settings.

## Build host

Ubuntu 22.04 or 24.04, a non-root user, about 200 GB of disk, 32 GB of RAM or more, many
cores, network access, and the Yocto host packages listed in the
[OpenBMC README](https://github.com/openbmc/openbmc#1-prerequisite).

## Build

```
git clone https://github.com/openbmc/openbmc
cd openbmc
git checkout "$(cat /path/to/meta-openbmc-x86/OPENBMC_REV)"
git clone <this repo> meta-openbmc-x86
. setup openbmc-x86
bitbake obmc-phosphor-image
```

The layer must be a real directory named `meta-openbmc-x86` inside the openbmc checkout, not a
symlink: `setup` finds machines with `find`, which does not follow symlinks.

Artifacts are in `build/openbmc-x86/tmp/deploy/images/openbmc-x86/`: `bzImage` and
`obmc-phosphor-image-openbmc-x86.cpio.gz`.

Then run, in order: `tests/static-check.sh`, `tests/check-machine.sh`, `tests/qemu-smoke.sh`.
`check-machine.sh` prints the real sizes: copy them into the table below.

## Sizes

Estimate, not measured.

| Item | Estimate |
| --- | --- |
| `bzImage` | 10 to 15 MiB |
| `cpio.gz` | 60 to 120 MiB |
| Unpacked rootfs in RAM | 150 to 250 MiB |

`INITRAMFS_MAXSIZE` caps the initrd at 256 MiB. The target machine needs at least 1 GiB of RAM.

## Before booting hardware

- CPU: Nehalem (about 2009) or newer. An older CPU dies with `illegal instruction`.
- RAM: at least 1 GiB.
- NIC: built in `e1000e`, `igb`, `r8169`, `tg3` and `virtio-net`. Check yours with
  `lspci -nn | grep -i ether`.
- Firmware: turn Secure Boot off, because the kernel and iPXE are unsigned. Enable network boot.
- Console: serial at 115200 baud, 8N1 (`ttyS0`), and the screen through `tty0`.

## Kernel options

`recipes-kernel/linux/linux-yocto/openbmc-x86.cfg` sets every option to `=y`. The names
`DRM_SIMPLEDRM`, `SYSFB_SIMPLEFB` and `FRAMEBUFFER_CONSOLE` were checked by reading the Kconfig
files of kernel v7.2 (the version of `linux-yocto_7.2.bb` at `OPENBMC_REV`):
[drivers/gpu/drm/sysfb/Kconfig](https://github.com/torvalds/linux/blob/v7.2/drivers/gpu/drm/sysfb/Kconfig),
[drivers/firmware/Kconfig](https://github.com/torvalds/linux/blob/v7.2/drivers/firmware/Kconfig),
[drivers/video/console/Kconfig](https://github.com/torvalds/linux/blob/v7.2/drivers/video/console/Kconfig).
`CONFIG_DRM` and `CONFIG_DRM_FBDEV_EMULATION` are there because `DRM_SIMPLEDRM` depends on `DRM`
and the console default follows the emulation. Neither was built here: `KMETA_AUDIT_WERROR:openbmc-x86 = "1"`
turns a dropped option into a build error on the first build.
