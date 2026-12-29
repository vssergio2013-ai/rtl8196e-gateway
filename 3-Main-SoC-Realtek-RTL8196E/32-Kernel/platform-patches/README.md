# Platform patches

This directory contains reviewed patches against the exact `rtl8196e-linux`
revision pinned in `../../../../platform.pin`.

The kernel wrapper creates a clean work copy of the pinned platform checkout
and applies every `*.patch` here with `git apply --check` before building.
The pinned checkout is never modified. A patch that does not apply exactly
stops the build.

## MOES NH-GWZ1 REV1.0.1

`0001-moes-nh-gwz1-dts.patch` adds:
- a separate MOES Device Tree and Kconfig board selection;
- the factory-observed five-partition SPI NOR layout;
- two VLAN-backed Ethernet interfaces using the factory-observed VID and
  member-port masks;
- the UART1 hardware-flow-control capability;
- an explicit no-nRST-GPIO board declaration, with driver guards so reset
  requests fail safely instead of touching the inherited Lidl GPIO12.

**Not ready for installation:** factory `untag-ports` masks and MOES switch
port wiring have not yet been recovered. The current zero masks are a
compile/bring-up placeholder only. The kernel build is a validation step,
not permission to flash the image.

Do not put Linux kernel-version patches here: those belong in the platform
repository's own `kernel/patches-<line>/` mechanism.
