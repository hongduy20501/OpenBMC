#!/usr/bin/env bash
# Owner runs on the build machine: boots bzImage and cpio.gz under QEMU and checks Redfish. Not run here.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)

[ $# -eq 2 ] || { echo "usage: $0 <bzImage> <cpio.gz>" >&2; exit 2; }
kernel=$1
initrd=$2
qemu=${QEMU:-qemu-system-x86_64}
command -v "$qemu" >/dev/null || { echo "FAIL missing tool: $qemu" >&2; exit 1; }
for f in "$kernel" "$initrd"; do
  [ -f "$f" ] || { echo "FAIL missing file: $f" >&2; exit 1; }
done

cmdline=$(sed -n 's/^kernel [^ ]* //p' "$root/pxe/boot.ipxe")
[ -n "$cmdline" ] || { echo "FAIL no kernel line in pxe/boot.ipxe" >&2; exit 1; }

work=$(mktemp -d)
serial=$work/serial.log
qpid=
cleanup() {
  [ -z "$qpid" ] || kill "$qpid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

die() {
  echo "FAIL $*" >&2
  tail -n 50 "$serial" >&2 2>/dev/null || true
  exit 1
}

"$qemu" -machine q35 -cpu Nehalem -m 1024 -display none -no-reboot \
  -kernel "$kernel" -initrd "$initrd" -append "$cmdline" \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:2443-:443 \
  -device e1000e,netdev=n0 \
  -serial "file:$serial" &
qpid=$!

fatal='Kernel panic|Failed to execute /init|Illegal instruction|Out of memory'
deadline=$((SECONDS + 600))
until grep -q 'login:' "$serial" 2>/dev/null; do
  grep -qE "$fatal" "$serial" 2>/dev/null && die "fatal line during boot"
  [ "$SECONDS" -lt "$deadline" ] || die "no login: prompt in 600 s"
  sleep 2
done
echo "ok   login prompt reached"

api=https://127.0.0.1:2443
code=000
deadline=$((SECONDS + 120))
until [ "$code" = 200 ] || [ "$SECONDS" -ge "$deadline" ]; do
  code=$(curl -sk -o /dev/null -w '%{http_code}' -u root:0penBmc "$api/redfish/v1" || true)
  sleep 2
done
[ "$code" = 200 ] || die "GET /redfish/v1 returned $code"
curl -sk -u root:0penBmc "$api/redfish/v1" | grep -q RedfishVersion || die "no RedfishVersion in /redfish/v1"
echo "ok   Redfish /redfish/v1 returns RedfishVersion"

code=$(curl -sk -o /dev/null -w '%{http_code}' -u root:wrong-password "$api/redfish/v1/Managers")
[ "$code" = 401 ] || die "wrong password on /redfish/v1/Managers returned $code"
echo "ok   wrong password gets 401"

read -r code type < <(curl -sk -o /dev/null -w '%{http_code} %{content_type}\n' "$api/")
if [ "$code" != 200 ] || [[ $type != text/html* ]]; then die "GET / returned $code $type"; fi
echo "ok   web UI returns 200 text/html"

echo "qemu-smoke: all checks passed"
