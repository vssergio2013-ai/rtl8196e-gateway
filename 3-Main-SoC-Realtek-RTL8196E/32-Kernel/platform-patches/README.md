# Platform patches

This directory contains reviewed patches against the exact `rtl8196e-linux`
revision pinned in `../../../../platform.pin`.

The kernel wrapper creates a clean work copy of the pinned platform checkout
and applies every `*.patch` here with `git apply --check` before building.
The pinned checkout is never modified. A patch that does not apply exactly
stops the build.

MOES board support patches will be added here after the board DTS, Kconfig,
kernel build selection, and flash partition map have been reconciled with the
factory dump and boot log.

Do not put Linux kernel-version patches here: those belong in the platform
repository's own `kernel/patches-<line>/` mechanism. These patches modify the
platform build recipe and its board-specific overlay.
