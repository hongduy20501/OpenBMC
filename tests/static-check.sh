#!/usr/bin/env bash
# Static acceptance for S1-S7: layout, config and script checks. Needs no build and no QEMU.
# The owner-run test scripts are not grepped here: their behaviour is what they run.
set -u
cd "$(dirname "$0")/.." || exit 2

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
has() { [ -f "$1" ] && grep -qE -- "$2" "$1"; }
lacks() { [ -f "$1" ] && ! grep -qE -- "$2" "$1"; }
rev_ok() { [ "$(grep -c . OPENBMC_REV 2>/dev/null)" = 1 ] && grep -qxE '[0-9a-f]{40}' OPENBMC_REV; }
old_name_free() { ! grep -rniI --exclude-dir=.git -e "f""rt" .; }
list_sh() { find . -path ./.git -prune -o -name '*.sh' -print; }
bash_n_all() {
  local f
  while IFS= read -r f; do bash -n "$f" || return 1; done < <(list_sh)
}
shellcheck_all() {
  local f
  while IFS= read -r f; do shellcheck "$f" || return 1; done < <(list_sh)
}

M=conf/machine/openbmc-x86.conf
B=recipes-kernel/linux/linux-yocto_%.bbappend
F=recipes-kernel/linux/linux-yocto/openbmc-x86.cfg
P=pxe/boot.ipxe
D=pxe/dnsmasq.conf

echo "== S1 machine, layer and kernel recipe"
check "S1 machine conf exists" test -f "$M"
check "S1 machine uses the corei7-64 tune" has "$M" '^DEFAULTTUNE *= *"corei7-64"'
check "S1 machine requires tune-corei7.inc" has "$M" 'tune-corei7\.inc'
check "S1 machine requires x86-base.inc" has "$M" 'x86-base\.inc'
check "S1 machine does not pull qemu or x86-64-v3" lacks "$M" 'qemu|x86-64-v3'
check "S1 machine image is cpio.gz" has "$M" '^IMAGE_FSTYPES *= *"cpio\.gz"'
check "S1 machine kernel is bzImage" has "$M" '^KERNEL_IMAGETYPE *= *"bzImage"'
check "S1 machine kernel provider is linux-yocto" has "$M" 'PREFERRED_PROVIDER_virtual/kernel *\?*= *"linux-yocto"'
check "S1 layer conf sets LAYERSERIES_COMPAT" has conf/layer.conf '^LAYERSERIES_COMPAT_'
check "S1 template local.conf.sample exists" test -f conf/templates/default/local.conf.sample
check "S1 template conf-notes.txt exists" test -f conf/templates/default/conf-notes.txt
check "S1 template bblayers lists meta-phosphor" has conf/templates/default/bblayers.conf.sample '##OEROOT##/meta-phosphor'
check "S1 template bblayers lists this layer" has conf/templates/default/bblayers.conf.sample '##OEROOT##/meta-openbmc-x86'
check "S1 bbappend marks the machine compatible" has "$B" 'COMPATIBLE_MACHINE:openbmc-x86'
check "S1 bbappend sets KMACHINE" has "$B" 'KMACHINE:openbmc-x86'
check "S1 OPENBMC_REV is one 40-hex SHA" rev_ok
check "S1 repo uses only openbmc-x86 names (no old prefix)" old_name_free

echo "== S2 initrd cap and README"
check "S2 machine caps the initrd at 256 MiB" has "$M" '^INITRAMFS_MAXSIZE *= *"262144"'
check "S2 INITRAMFS_FSTYPES follows IMAGE_FSTYPES" has "$M" '^INITRAMFS_FSTYPES *= *"(cpio\.gz|\$\{IMAGE_FSTYPES\})"'
check "S2 README states the 1 GiB minimum RAM" has README.md '1 GiB'
check "S2 README has the Secure Boot step" has README.md 'Secure Boot'
check "S2 README gives the serial speed" has README.md '115200'

echo "== S3 boot from RAM"
check "S3 boot.ipxe starts with #!ipxe" test "$(head -n1 "$P" 2>/dev/null)" = '#!ipxe'
check "S3 boot.ipxe has one kernel line" test "$(grep -c '^kernel ' "$P" 2>/dev/null)" = 1
check "S3 kernel line keeps both consoles" has "$P" '^kernel .*console=tty0 console=ttyS0,115200n8'
check "S3 kernel line names the initrd for the EFI stub" has "$P" '^kernel .* initrd=initrd( |$)'
check "S3 kernel line has no root= (RAM rootfs)" lacks "$P" '^kernel .*root='
check "S3 kernel line uses a relative URL" lacks "$P" '^kernel .*https?://'
check "S3 boot.ipxe loads initrd and boots" has "$P" '^initrd '
check "S3 boot.ipxe ends with boot" has "$P" '^boot$'

echo "== S4 network"
check "S4 kernel line sets net.ifnames=0" has "$P" '^kernel .*net\.ifnames=0'

echo "== S5 NIC drivers, EFI stub and audit"
for opt in E1000E IGB R8169 TG3 VIRTIO_NET VIRTIO_PCI EFI EFI_STUB DRM_SIMPLEDRM SYSFB_SIMPLEFB FRAMEBUFFER_CONSOLE NET_VENDOR_INTEL NET_VENDOR_REALTEK NET_VENDOR_BROADCOM; do
  check "S5 fragment sets CONFIG_$opt=y" has "$F" "^CONFIG_${opt}=y\$"
done
check "S5 fragment has no module (=m) option" lacks "$F" '=m$'
check "S5 bbappend turns kconfig audit into an error" has "$B" 'KMETA_AUDIT_WERROR:openbmc-x86 *= *"1"'
check "S5 bbappend adds the fragment for this machine" has "$B" 'SRC_URI:append:openbmc-x86.*openbmc-x86\.cfg'
check "S5 machine enables the efi feature" has "$M" 'MACHINE_FEATURES *\+= *"[^"]*efi'

echo "== S6 PXE server config"
check "S6 dnsmasq conf exists" test -f "$D"
check "S6 dnsmasq binds only listed interfaces" has "$D" 'bind-interfaces'
check "S6 dnsmasq disables DNS (port=0)" has "$D" 'port=0'
check "S6 dnsmasq enables TFTP" has "$D" 'enable-tftp'
check "S6 non-iPXE rules are tagged !ipxe" test "$(grep -c 'tag:!ipxe' "$D" 2>/dev/null)" -ge 2
bios_rules() { has "$D" 'set:bios,option:client-arch,0$' && has "$D" 'tag:!ipxe,tag:bios,undionly\.kpxe'; }
efi_rules() {
  has "$D" 'set:efi,option:client-arch,7$' && has "$D" 'set:efi,option:client-arch,9$' &&
    has "$D" 'tag:!ipxe,tag:efi,snponly\.efi'
}
check "S6 BIOS clients are matched on arch 0 and get undionly.kpxe" bios_rules
check "S6 UEFI clients are matched on arch 7 and 9 and get snponly.efi" efi_rules
check "S6 iPXE clients get the HTTP boot.ipxe URL" has "$D" ':8080/boot\.ipxe'
check "S6 iPXE is tagged by option 175 or user class" has "$D" 'ipxe,175|userclass.*iPXE'
check "S6 dnsmasq conf does not pin an interface" lacks "$D" '^interface='
check "S6 serve.sh is executable" test -x pxe/serve.sh
check "S6 serve.sh takes --iface" has pxe/serve.sh '--iface'
check "S6 serve.sh takes --addr" has pxe/serve.sh '--addr'
check "S6 serve.sh takes --range" has pxe/serve.sh '--range'
check "S6 serve.sh takes --kernel and --initrd" has pxe/serve.sh '--kernel.*--initrd|--initrd.*--kernel'
check "S6 serve.sh has no default interface" lacks pxe/serve.sh 'iface.*:-'

echo "== every *.sh"
check "shellcheck is installed (apt-get install shellcheck)" command -v shellcheck
check "every *.sh passes bash -n" bash_n_all
check "every *.sh passes shellcheck" shellcheck_all

echo
if [ "$fails" -gt 0 ]; then
  echo "static-check: $fails check(s) failed"
  exit 1
fi
echo "static-check: all checks passed"
