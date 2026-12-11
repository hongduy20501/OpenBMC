#!/usr/bin/env bash
# Owner runs as root on the build machine: netboots bzImage and cpio.gz under QEMU, BIOS and UEFI. Not run here.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)

if [ -z "${PXE_SMOKE_NETNS:-}" ]; then
  [ $# -eq 2 ] || { echo "usage: $0 <bzImage> <cpio.gz>" >&2; exit 2; }
  [ "$(id -u)" -eq 0 ] || { echo "FAIL run as root: dnsmasq and netns need it" >&2; exit 1; }
  for tool in qemu-system-x86_64 dnsmasq curl ip unshare; do
    command -v "$tool" >/dev/null || { echo "FAIL missing tool: $tool" >&2; exit 1; }
  done
  ovmf=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
  for f in "$1" "$2" "$ovmf"; do
    [ -f "$f" ] || { echo "FAIL missing file: $f (set OVMF_CODE for the UEFI firmware)" >&2; exit 1; }
  done
  export PXE_SMOKE_NETNS=1
  exec unshare -n "$0" "$@"
fi

kernel=$1
initrd=$2
ovmf=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
work=$(mktemp -d)
chmod 755 "$work" # dnsmasq drops to nobody and must traverse $work
spid=
qpid=
cur_serial=$work/none.serial

cleanup() {
  [ -z "$qpid" ] || kill "$qpid" 2>/dev/null || true
  [ -z "$spid" ] || kill "$spid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

die() {
  echo "FAIL $*" >&2
  tail -n 50 "$cur_serial" >&2 2>/dev/null || true
  tail -n 50 "$work/serve.log" >&2 2>/dev/null || true
  exit 1
}

fatal='PXE-E|No bootable device|Could not boot|Exec format error|Kernel panic|Illegal instruction'

# wait_for SECONDS PATTERN FILE: poll until PATTERN shows in FILE; fail on a fatal serial line.
wait_for() {
  local deadline=$((SECONDS + $1))
  until grep -q -- "$2" "$3" 2>/dev/null; do
    grep -qE "$fatal" "$cur_serial" 2>/dev/null && die "fatal line on serial"
    [ "$SECONDS" -lt "$deadline" ] || die "no '$2' within $1 s"
    sleep 2
  done
}

# The DHCP lease address for the guest, from the dnsmasq log.
lease_ip() {
  grep -oE 'DHCPACK\(br0\) [0-9.]+' "$work/serve.log" | tail -n1 | awk '{print $NF}' || true
}

redfish_ok() {
  local code=000 deadline=$((SECONDS + 120))
  [ -n "$1" ] || die "no DHCPACK in dnsmasq log"
  until [ "$code" = 200 ] || [ "$SECONDS" -ge "$deadline" ]; do
    code=$(curl -sk -o /dev/null -w '%{http_code}' -u root:0penBmc "https://$1/redfish/v1" || true)
    sleep 2
  done
  [ "$code" = 200 ] || die "Redfish on $1 returned $code"
}

start_serve() {
  : >"$work/serve.log"
  PXE_SCRATCH=$work/serve "$root/pxe/serve.sh" --iface br0 --addr 10.77.0.1 \
    --range 10.77.0.50,10.77.0.99 --kernel "$kernel" --initrd "$initrd" \
    >"$work/serve.log" 2>&1 &
  spid=$!
}

stop_serve() {
  kill "$spid" 2>/dev/null || true
  wait "$spid" 2>/dev/null || true
  spid=
}

# run_case NAME BOOT_FILE_IN_LOG QEMU_ARGS...
run_case() {
  local name=$1 expect=$2 ip
  shift 2
  cur_serial=$work/$name.serial
  start_serve
  qemu-system-x86_64 -machine q35 -cpu Nehalem -m 1024 -display none -no-reboot -boot n \
    -netdev tap,id=n0,ifname=tap0,script=no,downscript=no \
    "$@" -serial "file:$cur_serial" &
  qpid=$!
  wait_for 60 DHCPOFFER "$work/serve.log"
  grep -q "$expect" "$work/serve.log" || die "$name: dnsmasq never sent $expect"
  wait_for 900 'login:' "$cur_serial"
  ip=$(lease_ip)
  redfish_ok "$ip"
  echo "ok   $name: login prompt, Redfish 200 on $ip"
  kill "$qpid" 2>/dev/null || true
  wait "$qpid" 2>/dev/null || true
  qpid=
  stop_serve
}

ip link add br0 type bridge
ip tuntap add dev tap0 mode tap
ip link set tap0 master br0
ip addr add 10.77.0.1/24 dev br0
ip link set br0 up
ip link set tap0 up

run_case bios boot.ipxe -device e1000e,netdev=n0
run_case uefi snponly.efi -drive if=pflash,format=raw,readonly=on,file="$ovmf" -device virtio-net-pci,netdev=n0

echo "qemu-pxe-smoke: all checks passed"
