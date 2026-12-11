#!/usr/bin/env bash
# Serves iPXE over TFTP and the image over HTTP, with full DHCP, on one interface. Run as root
# on an isolated segment. Stays in the foreground; Ctrl-C or SIGTERM stops it and cleans up.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

usage() {
  echo "usage: $0 --iface IFACE --addr IP --range START,END --kernel FILE --initrd FILE [--ipxe-dir DIR]" >&2
  exit 2
}

iface="" addr="" range="" kernel="" initrd="" ipxe_dir=/usr/lib/ipxe
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case $1 in
    --iface) iface=$2 ;;
    --addr) addr=$2 ;;
    --range) range=$2 ;;
    --kernel) kernel=$2 ;;
    --initrd) initrd=$2 ;;
    --ipxe-dir) ipxe_dir=$2 ;;
    *) usage ;;
  esac
  shift 2
done
if [ -z "$iface" ] || [ -z "$addr" ] || [ -z "$range" ] || [ -z "$kernel" ] || [ -z "$initrd" ]; then usage; fi

[ ! -e "${PXE_SCRATCH:-}" ] || { echo "PXE_SCRATCH exists: $PXE_SCRATCH" >&2; exit 1; }
for f in "$ipxe_dir/undionly.kpxe" "$ipxe_dir/snponly.efi" "$kernel" "$initrd"; do
  [ -f "$f" ] || { echo "missing file: $f" >&2; exit 1; }
done
for tool in dnsmasq python3 ip; do
  command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done

routes=$(ip -4 route show default)
grep -qw "dev $iface" <<<"$routes" &&
  { echo "refusing: $iface holds the default route" >&2; exit 1; }

scratch=${PXE_SCRATCH:-$(mktemp -d)}
# shellcheck disable=SC2317  # invoked via trap
cleanup() {
  trap '' TERM INT
  kill "${pids[@]}" 2>/dev/null || true
  wait 2>/dev/null || true
  rm -rf "$scratch"
}
pids=()
trap cleanup EXIT
trap 'exit 143' TERM INT

mkdir -p "$scratch/tftp" "$scratch/http"
cp "$ipxe_dir/undionly.kpxe" "$ipxe_dir/snponly.efi" "$scratch/tftp/"
cp "$here/boot.ipxe" "$scratch/http/boot.ipxe"
cp "$kernel" "$scratch/http/bzImage"
cp "$initrd" "$scratch/http/initrd"
chmod -R a+rX "$scratch"

conf=$scratch/dnsmasq.conf
sed -e "s|@TFTP@|$scratch/tftp|" -e "s|@ADDR@|$addr|" -e "s|@SCRATCH@|$scratch|" \
  "$here/dnsmasq.conf" >"$conf"
printf 'interface=%s\ndhcp-range=%s,12h\n' "$iface" "$range" >>"$conf"
dnsmasq --test -C "$conf"

dnsmasq -k -C "$conf" &
pids+=("$!")
python3 -m http.server 8080 --bind "$addr" --directory "$scratch/http" &
pids+=("$!")
echo "serving on $iface ($addr): DHCP $range, TFTP, HTTP :8080" >&2
wait -n
echo "a server process exited" >&2
exit 1
