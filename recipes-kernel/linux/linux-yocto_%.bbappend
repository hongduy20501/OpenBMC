COMPATIBLE_MACHINE:openbmc-x86 = "openbmc-x86"
# Unverified: genericx86-64 uses common-pc-64; check-machine.sh catches "Could not locate BSP definition".
KMACHINE:openbmc-x86 = "common-pc-64"

FILESEXTRAPATHS:prepend := "${THISDIR}/linux-yocto:"
SRC_URI:append:openbmc-x86 = " file://openbmc-x86.cfg"
KMETA_AUDIT_WERROR:openbmc-x86 = "1"
