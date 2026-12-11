# meta-openbmc-x86

A Yocto layer that builds OpenBMC for generic x86-64 hardware as a `bzImage` plus a `cpio.gz`
initrd, to be netbooted into RAM. Machine: `openbmc-x86`. Pinned OpenBMC revision: `OPENBMC_REV`.

Limits: the whole system runs from RAM, so all state is lost on reboot. The login is the
OpenBMC default `root` / `0penBmc`. Use an isolated network segment or a direct cable only.

## Test status

Nothing that needs a build, QEMU, dnsmasq, shellcheck or hardware has been run here. The environment
that wrote this layer could not install them, so the owner runs every check marked "not run
here, owner runs". `bash -n` on every script ran here.

| Check | Runs on | Status |
| --- | --- | --- |
| `checks` GitHub Actions job (static-check, pxe-serve-check) | GitHub-hosted `ubuntu-24.04` | runs on every push; result is on the commit's checks, not recorded here |
| `build` GitHub Actions job (`build.yml`: image, `check-machine.sh`, `qemu-smoke.sh`) | GitHub-hosted `ubuntu-24.04`, dispatched by hand | not run here, owner dispatches |
| `bash -n` on every `*.sh` | any host | run here, passed |
| `tests/static-check.sh`, config and layout checks | any host | run here, passed |
| `tests/static-check.sh`, shellcheck checks | host with `shellcheck` | not run here, owner runs |
| `dnsmasq --test` on the rendered config | host with `dnsmasq-base` | not run here, owner runs |
| `tests/pxe-serve-check.sh`, refusals | any host | run here, passed |
| `tests/pxe-serve-check.sh`, serving in a netns | root, `dnsmasq-base`, netns | not run here, owner runs |
| BIOS `undionly.kpxe` chain | real BIOS hardware | not run here, owner runs |
| `tests/check-machine.sh` | build host, after `. setup openbmc-x86` | not run here, owner runs |
| `tests/qemu-smoke.sh` | build host, needs QEMU | not run here, owner runs |
| `tests/qemu-pxe-smoke.sh` | root, needs QEMU, OVMF, iPXE | not run here, owner runs |
| Real hardware boot | owner | not run here, owner runs |

Unverified until `check-machine.sh` runs: `KMACHINE:openbmc-x86 = "common-pc-64"`, and that
`obmc-phosphor-image` builds for a machine without the `obmc-bsp-common.inc` flash settings.

## CI

`.github/workflows/checks.yml` runs one job, `checks`, on every push and pull request. It installs
`shellcheck` and `dnsmasq-base`, then runs `bash tests/static-check.sh` and
`sudo tests/pxe-serve-check.sh`. This README does not record its result: read it on the commit's checks on GitHub.

`.github/workflows/build.yml` builds `obmc-phosphor-image` on a hosted runner, only when you dispatch it
(Actions tab, Run workflow). GitHub only offers a workflow that is on the default branch, and the cache
is shared only from there, so dispatch on `feature/openbmc-x86`.
A hosted job stops after 6 hours, so the build stops itself at 5 hours and saves its sstate to the
Actions cache. The step is then red with an `::error::`: that is the expected stop, not a failure to
fix. Dispatch again on `feature/openbmc-x86` and the build resumes from the cache. A full build is
estimated at several dispatches. The cache is 10 GB, evicts an entry unused for 7 days, and is keyed on
`OPENBMC_REV`, so dispatch again within 7 days; a new revision starts over. When the job finishes
it uploads the image as the `openbmc-x86-image` artifact, then runs `check-machine.sh` and
`qemu-smoke.sh`. None of this has run yet.

## Build host

Ubuntu 22.04 or 24.04, a non-root user, about 200 GB of disk, 32 GB of RAM or more, many
cores, network access, and the Yocto host packages listed in the
[OpenBMC README](https://github.com/openbmc/openbmc#1-prerequisite).

## Build

Nothing below was run by the author. Run it as the non-root build user.

1. Install the Yocto host packages from the
   [OpenBMC README](https://github.com/openbmc/openbmc#1-prerequisite), then the test tools:

   ```
   sudo apt-get install shellcheck dnsmasq-base qemu-system-x86 ovmf ipxe curl python3
   ```

2. Get this layer and read the pinned OpenBMC revision:

   ```
   cd ~
   git clone https://github.com/hongduy20501/OpenBMC.git meta-openbmc-x86-src
   cd meta-openbmc-x86-src
   git checkout feature/openbmc-x86
   cat OPENBMC_REV
   ```

3. Run the static checks (shellcheck must pass):

   ```
   tests/static-check.sh
   ```

4. Get OpenBMC at that revision and copy the layer in. Put the SHA from `OPENBMC_REV` in place
   of `<SHA>`. The layer must be a real directory named `meta-openbmc-x86`, not a symlink:
   `setup` finds machines with `find`, which does not follow symlinks.

   ```
   cd ~
   git clone https://github.com/openbmc/openbmc
   cd openbmc
   git checkout <SHA>
   cp -r ~/meta-openbmc-x86-src meta-openbmc-x86
   ```

5. Build. The first build is estimated at 2 to 4 hours:

   ```
   . setup openbmc-x86
   bitbake obmc-phosphor-image
   ```

6. Run the checks in order, from `~/openbmc/meta-openbmc-x86`, in the same shell that ran
   `. setup`. `check-machine.sh` prints the real sizes: copy them into the table below.

   ```
   cd ~/openbmc/meta-openbmc-x86
   D=~/openbmc/build/openbmc-x86/tmp/deploy/images/openbmc-x86
   tests/check-machine.sh
   tests/qemu-smoke.sh $D/bzImage $D/obmc-phosphor-image-openbmc-x86.cpio.gz
   sudo tests/pxe-serve-check.sh
   sudo tests/qemu-pxe-smoke.sh $D/bzImage $D/obmc-phosphor-image-openbmc-x86.cpio.gz
   ```

   Artifacts are in `build/openbmc-x86/tmp/deploy/images/openbmc-x86/`: `bzImage` and
   `obmc-phosphor-image-openbmc-x86.cpio.gz`.

7. Real hardware: see [Serve the image over PXE](#serve-the-image-over-pxe) and
   [Boot real hardware](#boot-real-hardware).

If a step fails, send the last 50 lines of its log.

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

## Serve the image over PXE

`pxe/serve.sh` runs full DHCP, TFTP and HTTP on one interface, as root, in the foreground. It
needs `dnsmasq-base`, `python3` and `ipxe` (`/usr/lib/ipxe/undionly.kpxe` and `snponly.efi`).
Use an isolated segment or a direct cable: the DHCP server answers every client on the wire.
It refuses an `--iface` that holds the default route, and an existing `PXE_SCRATCH` directory.

```
sudo pxe/serve.sh --iface enp3s0 --addr 192.168.77.1 --range 192.168.77.50,192.168.77.99 \
  --kernel build/openbmc-x86/tmp/deploy/images/openbmc-x86/bzImage \
  --initrd build/openbmc-x86/tmp/deploy/images/openbmc-x86/obmc-phosphor-image-openbmc-x86.cpio.gz
```

Give `--iface` the address `--addr` first (`ip addr add 192.168.77.1/24 dev enp3s0`). The
script refuses to start if an argument or a file is missing, runs `dnsmasq --test` on the
config it renders, and stages only the two iPXE files for TFTP and only `boot.ipxe`, `bzImage`
and `initrd` for HTTP (`<addr>:8080`). DNS is off (`port=0`). Ctrl-C stops both servers and
removes the scratch directory. Its log shows `DHCPOFFER`, `DHCPACK` and each file served.

Boot order: the firmware PXE loads `undionly.kpxe` (BIOS) or `snponly.efi` (UEFI), iPXE asks
DHCP again and gets `http://<addr>:8080/boot.ipxe`, which loads `bzImage` and `initrd`.

## Boot real hardware

1. Check the target first: `lspci -nn | grep -i ether`, CPU Nehalem or newer, RAM at least 1 GiB.
2. In the firmware: Secure Boot off, network boot on, UEFI or legacy BIOS (both are served).
3. Cable the machine to the isolated segment only, with nothing else answering DHCP there.
4. Open the serial console at 115200 baud, 8N1. The screen shows the same output on `tty0`.
5. Run `pxe/serve.sh` (above), then power the machine on and boot from the network.
6. Expect in order: DHCP offer, iPXE, `boot.ipxe`, kernel, `login:`.
7. Log in as `root` with `0penBmc`, or check from another host on the segment:
   `curl -k -u root:0penBmc https://<lease ip>/redfish/v1`.

The login is the OpenBMC default and everything runs from RAM: never connect this to a shared
network.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| No `DHCPOFFER` in the log, or `PXE-E` on screen | Wrong `--iface`, cable or VLAN |
| iPXE loads itself again and again | A non-iPXE rule lost its `tag:!ipxe` in `pxe/dnsmasq.conf` |
| `Exec format error` or the firmware refuses the file | Secure Boot still on, or the kernel lacks the EFI stub |
| `illegal instruction` at boot | CPU older than Nehalem |
| No `eth0` after the kernel starts | The NIC is not in the built-in list (see Before booting hardware) |
| Out of memory or `initramfs` unpack failure | Less than 1 GiB of RAM |
| `serve.sh` says `missing file` | Missing iPXE binaries: `apt-get install ipxe`, or pass `--ipxe-dir` |

## Send back to the team

After a boot attempt, send: the serial console log, the `serve.sh` log, `lspci -nn` of the
target, and the output of every script in the Test status table that you ran.

## Test PXE under QEMU first

`tests/qemu-pxe-smoke.sh <bzImage> <cpio.gz>` netboots the image twice, as root, inside a
private network namespace with a bridge and a tap device, so it never touches a host
interface: a BIOS case (SeaBIOS, e1000e) and a UEFI case (OVMF, virtio-net). Each case must reach
`login:`, get Redfish 200 on its lease, and show the iPXE file and `boot.ipxe` in the
`serve.sh` log. It needs `qemu-system-x86` 8.0 or newer, `ovmf` (`OVMF_CODE` sets the firmware
path), `ipxe`, `dnsmasq-base` and `curl`. Run `tests/pxe-serve-check.sh` first.
The BIOS case gets `boot.ipxe` straight from QEMU's iPXE ROM, so `undionly.kpxe` is only
exercised on real BIOS hardware.
