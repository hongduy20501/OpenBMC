#!/usr/bin/env bash
# Owner runs after `. setup openbmc-x86` on the build machine: builds the image, checks config and artifacts. Not run here.
set -u

command -v bitbake >/dev/null || {
  echo "FAIL bitbake not found: run after \`. setup openbmc-x86\`" >&2
  exit 1
}

log=$(mktemp)
scratch=$(mktemp -d)
trap 'rm -rf "$log" "$scratch"' EXIT
if ! bitbake obmc-phosphor-image >"$log" 2>&1; then
  tail -n 200 "$log" >&2
  echo "FAIL build: bitbake obmc-phosphor-image" >&2
  exit 1
fi

conf=$(bitbake -e obmc-phosphor-image)
val() { awk -F'"' -v k="$1" 'index($0, k "=\"") == 1 { print $2; exit }' <<<"$conf"; }
fail=0
expect() {
  local got
  got=$(val "$1")
  if [ "$got" = "$2" ]; then
    echo "ok   $1=$got"
  else
    echo "FAIL $1: want '$2', got '$got'" >&2
    fail=1
  fi
}
expect IMAGE_FSTYPES cpio.gz
expect KERNEL_IMAGETYPE bzImage
expect PREFERRED_PROVIDER_virtual/kernel linux-yocto
expect DEFAULTTUNE corei7-64
expect INITRAMFS_MAXSIZE 262144
expect INITRAMFS_FSTYPES cpio.gz

case "$(val TUNE_CCARGS)" in
  *-march=nehalem*) echo "ok   TUNE_CCARGS has -march=nehalem" ;;
  *) echo "FAIL TUNE_CCARGS lacks -march=nehalem" >&2; fail=1 ;;
esac
case "$(val TUNE_CCARGS)" in
  *x86-64-v3*) echo "FAIL TUNE_CCARGS uses x86-64-v3" >&2; fail=1 ;;
esac

if grep -rqs --include='log.do_kernel_metadata*' 'Could not locate BSP definition' "$(val TMPDIR)"; then
  echo "FAIL linux-yocto: no BSP definition for openbmc-x86" >&2
  fail=1
fi

deploy=$(val DEPLOY_DIR_IMAGE)
cpio="$deploy/obmc-phosphor-image-openbmc-x86.cpio.gz"
for f in "$deploy/bzImage" "$cpio"; do
  [ -f "$f" ] || { echo "FAIL missing artifact: $f" >&2; fail=1; }
done
if [ -n "$(find "$deploy" -mindepth 1 -maxdepth 1 \( -name '*.wic*' -o -name '*.ext4*' -o -name '*.mtd*' -o -name 'u-boot*' \) -print -quit 2>/dev/null)" ]; then
  echo "FAIL unexpected image types in $deploy" >&2
  fail=1
fi

unpacked=$(zcat "$cpio" 2>/dev/null | wc -c)
echo "size: bzImage $(stat -c %s "$deploy/bzImage" 2>/dev/null) B, cpio.gz $(stat -c %s "$cpio" 2>/dev/null) B, rootfs unpacked $unpacked B"
if [ "$unpacked" -gt 268435456 ]; then
  echo "FAIL rootfs unpacked is over 256 MiB" >&2
  fail=1
fi

(cd "$scratch" && zcat "$cpio" | cpio -idm --quiet) || { echo "FAIL unpack $cpio" >&2; fail=1; }
# init_is_systemd ROOT: follow /init inside ROOT, re-rooting absolute links, never the host.
init_is_systemd() {
  local p=$1/init t n=0
  while [ -L "$p" ] && [ "$n" -lt 16 ]; do
    t=$(readlink "$p")
    case $t in /*) p=$1$t ;; *) p=${p%/*}/$t ;; esac
    n=$((n + 1))
  done
  case $p in */systemd) [ -f "$p" ] ;; *) false ;; esac
}
if init_is_systemd "$scratch"; then
  echo "ok   /init resolves to systemd inside the image"
else
  echo "FAIL /init does not resolve to systemd inside the image" >&2; fail=1
fi

exit "$fail"
