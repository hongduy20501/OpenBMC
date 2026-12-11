#!/usr/bin/env bash
# Checks pxe/serve.sh. Refusals run anywhere. Serving runs on a dummy NIC in a private netns, as root.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)

if [ -z "${PXE_CHECK_NETNS:-}" ] && [ "$(id -u)" -eq 0 ] && unshare -n true 2>/dev/null; then
  export PXE_CHECK_NETNS=1
  exec unshare -n "$0" "$@"
fi

fails=0
check() {
  local name=$1
  shift
  if "$@" >/dev/null 2>&1; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    fails=$((fails + 1))
  fi
}

ADDR=10.77.0.1
PORT=8080
work=$(mktemp -d)
chmod 755 "$work" # dnsmasq drops to nobody and must traverse $work
spid=
cleanup() {
  [ -z "$spid" ] || kill "$spid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work/ipxe" "$work/empty"
printf 'undionly\n' >"$work/ipxe/undionly.kpxe"
printf 'snponly\n' >"$work/ipxe/snponly.efi"
printf 'kernel\n' >"$work/bzImage"
printf 'initrd\n' >"$work/initrd"

echo "== refusals (no process may start)"
check "pxe/serve.sh exists and is executable" test -x "$root/pxe/serve.sh"
no_args_out=$("$root/pxe/serve.sh" 2>&1)
no_args_rc=$?
no_args_ok() { [ "$no_args_rc" -ne 0 ] && grep -qi usage <<<"$no_args_out"; }
check "no args: exits non-zero and prints usage" no_args_ok

# shellcheck disable=SC2016  # $1..$3 expand in the inner bash
check "missing --addr: exits non-zero" \
  bash -c '[ -x "$1" ] && ! "$1" --iface pxe0 --range 10.77.0.50,10.77.0.99 --kernel "$2" --initrd "$3" >/dev/null 2>&1' _ \
  "$root/pxe/serve.sh" "$work/bzImage" "$work/initrd"

empty_out=$("$root/pxe/serve.sh" --iface pxe0 --addr "$ADDR" --range 10.77.0.50,10.77.0.99 \
  --kernel "$work/bzImage" --initrd "$work/initrd" --ipxe-dir "$work/empty" 2>&1)
check "missing iPXE binary: names undionly.kpxe" grep -q undionly.kpxe <<<"$empty_out"

missing_out=$("$root/pxe/serve.sh" --iface pxe0 --addr "$ADDR" --range 10.77.0.50,10.77.0.99 \
  --kernel "$work/bzImage" --initrd "$work/missing" --ipxe-dir "$work/ipxe" 2>&1)
check "missing artifact: names the file" grep -q "$work/missing" <<<"$missing_out"

keep=$work/keep
mkdir "$keep" && printf 'keep\n' >"$keep/sentinel"
keep_out=$(PXE_SCRATCH=$keep timeout 20 "$root/pxe/serve.sh" --iface pxe0 --addr "$ADDR" --range 10.77.0.50,10.77.0.99 \
  --kernel "$work/bzImage" --initrd "$work/initrd" --ipxe-dir "$work/ipxe" 2>&1)
keep_rc=$?
keep_refused() { [ "$keep_rc" -ne 0 ] && grep -q "$keep" <<<"$keep_out" && [ -f "$keep/sentinel" ]; }
check "existing PXE_SCRATCH is refused and kept" keep_refused

stub=$work/stub
mkdir "$stub"
printf '#!/bin/sh\necho "default via 10.0.0.1 dev pxe0 proto dhcp metric 100"\nsleep 1\necho "default via 10.0.1.1 dev wlan0 proto dhcp metric 600"\n' >"$stub/ip"
printf '#!/bin/sh\nexit 1\n' >"$stub/dnsmasq"
cp "$stub/dnsmasq" "$stub/python3"
chmod +x "$stub"/ip "$stub"/dnsmasq "$stub"/python3
race_out=$(PATH=$stub:$PATH PXE_SCRATCH=$work/race timeout 20 "$root/pxe/serve.sh" --iface pxe0 --addr "$ADDR" \
  --range 10.77.0.50,10.77.0.99 --kernel "$work/bzImage" --initrd "$work/initrd" --ipxe-dir "$work/ipxe" 2>&1)
race_rc=$?
race_refused() { [ "$race_rc" -ne 0 ] && grep -q 'default route' <<<"$race_out" && [ ! -e "$work/race" ]; }
check "uplink listed first among two default routes is refused" race_refused

echo "== serving (needs the private netns)"
if [ -z "${PXE_CHECK_NETNS:-}" ]; then
  echo "FAIL netns unavailable: unshare -n is not permitted here, so the serving checks did not run"
  fails=$((fails + 1))
else
  for tool in dnsmasq curl ip ss; do
    command -v "$tool" >/dev/null || { echo "FAIL missing tool: $tool (apt-get install dnsmasq-base curl iproute2)" >&2; exit 1; }
  done

  # shellcheck disable=SC2054  # the comma is part of the one --range value
  serve_args=(--iface pxe0 --addr "$ADDR" --range 10.77.0.50,10.77.0.99
    --kernel "$work/bzImage" --initrd "$work/initrd" --ipxe-dir "$work/ipxe")
  ip link add pxe0 type dummy || { echo "FAIL cannot create dummy NIC pxe0" >&2; exit 1; }
  ip addr add "$ADDR/24" dev pxe0
  ip link set pxe0 up
  ip link set lo up
  umask 077 # scratch is then 0700 as mktemp makes it
  PXE_SCRATCH=$work/serve "$root/pxe/serve.sh" "${serve_args[@]}" >"$work/serve.log" 2>&1 &
  spid=$!
  umask 022

  deadline=$((SECONDS + 30))
  until ss -ltn | grep -q "$ADDR:$PORT"; do
    kill -0 "$spid" 2>/dev/null || { tail -n 30 "$work/serve.log" >&2; echo "FAIL serve.sh exited early" >&2; exit 1; }
    [ "$SECONDS" -lt "$deadline" ] || { tail -n 30 "$work/serve.log" >&2; echo "FAIL nothing listens on $ADDR:$PORT" >&2; exit 1; }
    sleep 1
  done

  check "rendered dnsmasq config passes dnsmasq --test" dnsmasq --test -C "$work/serve/dnsmasq.conf"
  conf_has() { grep -qE -- "$1" "$work/serve/dnsmasq.conf"; }
  check "config binds the PXE interface only" conf_has '^interface=pxe0'
  check "config sets bind-interfaces" conf_has '^bind-interfaces'
  check "config disables DNS with port=0" conf_has '^port=0'
  check "config serves TFTP" conf_has '^enable-tftp'
  check "BIOS clients get undionly.kpxe" conf_has 'tag:!ipxe,tag:bios,undionly\.kpxe'
  check "UEFI clients get snponly.efi" conf_has 'tag:!ipxe,tag:efi,snponly\.efi'
  check "iPXE clients get the HTTP boot.ipxe URL" conf_has "http://$ADDR:$PORT/boot\.ipxe"
  check "non-iPXE rules are tagged !ipxe" test "$(grep -c 'tag:!ipxe' "$work/serve/dnsmasq.conf")" -ge 2

  check "TFTP root holds only the two iPXE files" \
    test "$(ls -1 "$work/serve/tftp")" = "$(printf '%s\n' snponly.efi undionly.kpxe)"
  check "HTTP root holds only boot.ipxe, bzImage and initrd" \
    test "$(ls -1 "$work/serve/http")" = "$(printf '%s\n' boot.ipxe bzImage initrd)"

  served_ok() {
    local f src
    for f in boot.ipxe bzImage initrd; do
      case $f in
        boot.ipxe) src=$root/pxe/boot.ipxe ;;
        bzImage) src=$work/bzImage ;;
        *) src=$work/initrd ;;
      esac
      curl -sf "http://$ADDR:$PORT/$f" -o "$work/got" || return 1
      cmp -s "$work/got" "$src" || return 1
    done
  }
  check "GET of boot.ipxe, bzImage and initrd returns the source bytes" served_ok

  tftp_ok() {
    local f
    for f in undionly.kpxe snponly.efi; do
      curl -sf "tftp://$ADDR/$f" -o "$work/got" || return 1
      cmp -s "$work/got" "$work/ipxe/$f" || return 1
    done
  }
  check "TFTP GET of undionly.kpxe and snponly.efi returns the source bytes" tftp_ok

  code_is() { [ "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "$1")" = "$2" ]; }
  check "unknown path returns 404" code_is "http://$ADDR:$PORT/nope" 404
  check "dot-dot path returns 404" code_is "http://$ADDR:$PORT/../etc/passwd" 404

  bind_ok() {
    ss -ltn | grep -q "$ADDR:$PORT" && ! ss -ltn | grep -qE "0\.0\.0\.0:$PORT|\*:$PORT|\[::\]:$PORT"
  }
  check "HTTP binds the PXE address, not 0.0.0.0" bind_ok

  kill "$spid" 2>/dev/null || true
  wait "$spid" 2>/dev/null || true
  spid=
  check "stop leaves no dnsmasq or http.server running" test -z "$(pgrep -f "$work" || true)"
  check "stop removes the PXE scratch directory" test ! -e "$work/serve"

  ip link add up0 type dummy
  ip addr add 10.78.0.1/24 dev up0
  ip link set up0 up
  ip route add default dev up0
  uplink_out=$(PXE_SCRATCH=$work/uplink timeout 20 "$root/pxe/serve.sh" --iface up0 --addr 10.78.0.1 \
    --range 10.78.0.50,10.78.0.99 --kernel "$work/bzImage" --initrd "$work/initrd" --ipxe-dir "$work/ipxe" 2>&1)
  uplink_rc=$?
  uplink_refused() { [ "$uplink_rc" -ne 0 ] && grep -q 'default route' <<<"$uplink_out" && [ ! -e "$work/uplink" ]; }
  check "iface holding the default route is refused before any scratch" uplink_refused
  ip route del default dev up0
  ip link del up0
fi

echo
if [ "$fails" -gt 0 ]; then
  echo "pxe-serve-check: $fails check(s) failed"
  exit 1
fi
echo "pxe-serve-check: all checks passed"
