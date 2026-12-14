#!/usr/bin/env bash
# Static acceptance for S1-S8: layout, config and script checks. Needs no build and no QEMU.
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
# `read` returns 1 on EOF, so a curl -w format piped into it needs a trailing \n under set -e.
read_w_newline() { ! grep -hE --exclude=static-check.sh 'read .*curl .*-w' tests/*.sh pxe/*.sh | grep -vE -- "-w '[^']*\\\\n'"; }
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
for opt in E1000E IGB R8169 TIGON3 VIRTIO_NET VIRTIO_PCI EFI EFI_STUB DRM_SIMPLEDRM SYSFB_SIMPLEFB FRAMEBUFFER_CONSOLE NET_VENDOR_INTEL NET_VENDOR_REALTEK NET_VENDOR_BROADCOM; do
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

W=.github/workflows/checks.yml
each_wf() { # run "$1" on every workflow file; fail when there is none
  local f n=0
  for f in .github/workflows/*.y{,a}ml; do
    [ -f "$f" ] || continue
    n=$((n + 1))
    "$1" "$f" || return 1
  done
  [ "$n" -gt 0 ]
}
triggers_ok() { has "$W" '^on:' && has "$W" '^ +push:' && has "$W" '^ +pull_request:'; }
perm_ok() { has "$1" '^permissions:' && has "$1" '^ +contents: read'; }
pinned() { [ -f "$1" ] && ! grep -E '^ *(- )?uses:' "$1" | grep -qvE '@[0-9a-f]{40}'; }
no_prt() { lacks "$1" 'pull_request_target'; }
runs_on_ubuntu() { ! grep -E '^ *runs-on:' "$1" | grep -qvE 'runs-on: *ubuntu-[0-9]+\.[0-9]+ *$'; }
no_mask() { lacks "$1" 'continue-on-error|\|\| *(true|:)'; }
checkout_no_creds() { has "$W" 'actions/checkout@' && has "$W" 'persist-credentials: *false'; }
apt_ok() {
  has "$W" 'apt-get install' && has "$W" '--no-install-recommends' &&
    has "$W" 'shellcheck' && has "$W" 'dnsmasq-base'
}
no_selfhosted_anywhere() { [ -d .github/workflows ] && ! grep -rqI 'self-hosted' .github/workflows; }
readme_checks_row() {
  # shellcheck disable=SC2016  # backticks are literal in the grep pattern
  awk '/^## Test status/{on=1; next} /^## /{on=0} on' README.md | grep -q '`checks`'
}

echo "== S8 CI checks"
check "S8 checks workflow file exists" test -f "$W"
check "S8 checks workflow runs on push and pull_request" triggers_ok
check "S8 checks workflow runs on ubuntu-24.04" has "$W" 'runs-on: *ubuntu-24\.04'
check "S8 checks workflow never uses a self-hosted runner" lacks "$W" 'self-hosted'
check "S8 every workflow sets permissions: contents: read" each_wf perm_ok
check "S8 no workflow uses pull_request_target" each_wf no_prt
check "S8 every uses: is pinned to a 40-hex SHA" each_wf pinned
check "S8 every runs-on in every workflow is a GitHub-hosted ubuntu label" each_wf runs_on_ubuntu
check "S8 no workflow masks a failure" each_wf no_mask
check "S8 checkout sets persist-credentials: false" checkout_no_creds
check "S8 installs shellcheck and dnsmasq-base with --no-install-recommends" apt_ok
check "S8 checks workflow runs tests/static-check.sh" has "$W" 'tests/static-check\.sh'
check "S8 checks workflow runs sudo tests/pxe-serve-check.sh" has "$W" 'sudo +tests/pxe-serve-check\.sh'
check "S8 checks workflow references no secrets" lacks "$W" 'secrets'
check "S8 no workflow under .github/workflows uses a self-hosted runner" no_selfhosted_anywhere
check "S8 README Test status table names the checks job" readme_checks_row
check "S8 README records no CI result" lacks README.md 'not yet run on GitHub|result is unverified'

BW=.github/workflows/build.yml
triggers_dispatch_only() {
  has "$BW" 'workflow_dispatch' && lacks "$BW" '^ +(push|pull_request|schedule):|^on: *\[? *(push|pull_request|schedule)'
}
checkouts_no_creds() {
  local n
  n=$(grep -c 'actions/checkout@' "$BW") || return 1
  [ "$n" -gt 0 ] && [ "$n" = "$(grep -c 'persist-credentials: *false' "$BW")" ]
}
bb_tuning() {
  has "$BW" 'INHERIT \+= *"rm_work"' && has "$BW" 'BB_NUMBER_THREADS *= *"4"' && has "$BW" 'PARALLEL_MAKE *= *"-j 3"'
}
cache_split() { has "$BW" 'actions/cache/restore@' && has "$BW" 'actions/cache/save@'; }
threshold_once() { [ "$(grep -o '9\.5' "$BW" | wc -l)" -eq 1 ]; }
setup_before_check() {
  local s c
  s=$(grep -n 'setup openbmc-x86' "$BW" | head -n1 | cut -d: -f1)
  c=$(grep -n 'check-machine\.sh' "$BW" | head -n1 | cut -d: -f1)
  [ -n "$s" ] && [ -n "$c" ] && [ "$s" -lt "$c" ]
}
upload_ok() {
  has "$BW" 'actions/upload-artifact@' && has "$BW" 'name: openbmc-x86-image' &&
    has "$BW" 'if-no-files-found: error' && has "$BW" 'deploy/images/openbmc-x86' &&
    has "$BW" 'bzImage' && has "$BW" 'obmc-phosphor-image-openbmc-x86\.cpio\.gz'
}

echo "== S9 CI build"
check "S9 build workflow file exists" test -f "$BW"
check "S9 build workflow runs only on workflow_dispatch" triggers_dispatch_only
check "S9 build workflow references no secrets" lacks "$BW" 'secrets'
check "S9 every checkout in the build workflow sets persist-credentials: false" checkouts_no_creds
check "S9 build workflow lifts the AppArmor user-namespace restriction" has "$BW" 'apparmor_restrict_unprivileged_userns *= *0'
check "S9 build workflow adds rm_work and sets BB_NUMBER_THREADS and PARALLEL_MAKE" bb_tuning
check "S9 bitbake runs under timeout -s INT" has "$BW" 'timeout -s INT.*bitbake obmc-phosphor-image'
check "S9 bitbake -m in the trap runs under its own timeout" has "$BW" 'timeout .*bitbake -m'
check "S9 bitbake is never piped, so its exit code reaches the trap" lacks "$BW" 'bitbake[^|]*\|[^|]'
check "S9 build workflow sets an EXIT trap" has "$BW" 'trap .*EXIT'
check "S9 sstate is restored and saved with actions/cache restore and save" cache_split
check "S9 the sstate save step runs under if: always()" has "$BW" 'if: always\(\) && steps\.[A-Za-z0-9_-]+\.outputs\.cache-primary-key'
check "S9 the deadline stop fails with an ::error:: that says to dispatch again" has "$BW" '::error::.*dispatch'
check "S9 an empty sstate restore logs a ::warning::" has "$BW" '::warning::'
check "S9 the 9.5 GiB sstate ceiling appears once in the build workflow" threshold_once
check "S9 README CI section names the build workflow" has README.md 'build\.yml'
check "S9 README says to dispatch again after a deadline stop" has README.md 'dispatch again'
check "S9 README names the branch to dispatch on" has README.md 'dispatch.*feature/openbmc-x86|feature/openbmc-x86.*dispatch'
check "S9 README names the 7-day cache window" has README.md '7 days'
check "S9 README no longer says a full build is not in CI" lacks README.md 'A full build is not in CI'

echo "== S10 CI build checks"
check "S10 build workflow installs qemu-system-x86 with --no-install-recommends" has "$BW" 'apt-get install .*--no-install-recommends.*qemu-system-x86'
check "S10 build workflow uploads bzImage and the cpio.gz with if-no-files-found: error" upload_ok
check "S10 build workflow runs check-machine.sh after sourcing setup" setup_before_check
# `. setup` cds into the build directory, so a relative script path after it does not resolve.
check "S10 check-machine.sh is called by absolute path after setup" has "$BW" '^ +"[$]GITHUB_WORKSPACE/openbmc/meta-openbmc-x86/tests/check-machine\.sh"$'
check "S10 build workflow runs qemu-smoke.sh on the deployed bzImage and cpio.gz" has "$BW" 'qemu-smoke\.sh.*bzImage.*cpio\.gz'
check "S10 a curl -w format fed to read ends in a newline" read_w_newline
check "S10 build workflow installs ovmf, ipxe and dnsmasq-base for the PXE netboot" has "$BW" 'apt-get install .*--no-install-recommends.* ovmf .*ipxe .*dnsmasq-base'
check "S10 build workflow runs qemu-pxe-smoke.sh under sudo by absolute path on the deployed images" has "$BW" '^ +sudo "[$]GITHUB_WORKSPACE/openbmc/meta-openbmc-x86/tests/qemu-pxe-smoke\.sh" "[$]D/bzImage" "[$]D/obmc-phosphor-image-openbmc-x86\.cpio\.gz"$'

echo "== S11 image runtime providers"
PG=recipes-phosphor/packagegroups/packagegroup-openbmc-x86-apps.bb
check "S11 packagegroup recipe exists" test -f "$PG"
check "S11 packagegroup RPROVIDES virtual-obmc-system-mgmt" has "$PG" '^RPROVIDES:[^ ]+ \+= *"virtual-obmc-system-mgmt"'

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
