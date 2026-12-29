#!/bin/bash
# build_userdata.sh — Build JFFS2 userdata partition for RTL8196E
#
# By default, this script packages the JFFS2 image from the binaries already
# committed in skeleton/usr/bin/ — boothold, nano, otbr-agent, ot-ctl, vi —
# and skeleton/usr/sbin/ — s40button and friends.  WireGuard is NOT built or
# installed here: see wireguard/README.md.
# It does NOT rebuild those binaries in the default flow.
#
# To rebuild all userland binaries (boothold, s40button, nano, otbr-agent,
# ot-ctl) from source, pass --rebuild-components (full flow) or
# --components-only (skip the image). The ot-br-posix step clones a large
# upstream tree and can take ~30 min on first run.
#
# The UART<->TCP bridge (formerly userspace serialgateway) is now in-kernel
# (CONFIG_RTL8196E_UART_BRIDGE=y in the 6.18 kernel); nothing to build here.
#
# Usage:
#   ./build_userdata.sh                       # Package image from skeleton (default)
#   ./build_userdata.sh --rebuild-components  # Rebuild all components, then image
#   ./build_userdata.sh --components-only     # Rebuild all components, skip image
#   ./build_userdata.sh --jffs2-only          # Alias of default (used by flash scripts)
#   ./build_userdata.sh --jffs2-only -q       # Quiet mode (used by build_fullflash)
#
# Rebuilt on --rebuild-components / --components-only:
#   +-----------------+----------------------------------------------+-------------+
#   | Component       | Source                                       | License     |
#   +-----------------+----------------------------------------------+-------------+
#   | boothold        | boothold/src/boothold.c (local)              | MIT         |
#   | s40button       | s40button/src/s40button.c (local)            | MIT         |
#   | nano            | https://www.nano-editor.org/                 | GPL-3.0     |
#   | ncursesw        | https://ftp.gnu.org/gnu/ncurses/             | MIT         |
#   | otbr-agent      | https://github.com/openthread/ot-br-posix    | BSD-3       |
#   | ot-ctl          | (same as otbr-agent)                         | BSD-3       |
#   +-----------------+----------------------------------------------+-------------+
#
# Note: vi is a symlink to nano (OpenVi doesn't support UTF-8/emojis)
#
# Output: userdata.bin (ready to flash)
#
# Flash: GD25Q128 (16MB SPI NOR, 64KB erase blocks)
#
# J. Nilo - December 2025

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="${SCRIPT_DIR}/.."
INSTALL_DIR="${SCRIPT_DIR}/skeleton/usr/bin"

# Host requirements, then PATH normalisation. Sourced here rather than left to
# the callers because this script is also run directly. See lib/hostcheck.sh
# (mkfs.jffs2 is Linux-only) and lib/hostpath.sh (it lives in /usr/sbin, which
# some distributions keep out of a non-root PATH).
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/../../lib/hostcheck.sh"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/../../lib/hostpath.sh"

# Default: package the JFFS2 image from the binaries committed in skeleton/
# (boothold, nano, otbr-agent, ot-ctl, vi → nano). Rebuilding those binaries
# is opt-in via --rebuild-components (full flow) or --components-only (no image).
BUILD_COMPONENTS=0
BUILD_IMAGE=1
QUIET=0

# Parse arguments
for arg in "$@"; do
    case $arg in
        --jffs2-only)
            # Kept for backward compatibility with flash_userdata.sh,
            # build_fullflash.sh and create_fullflash.sh — same as default.
            BUILD_COMPONENTS=0
            BUILD_IMAGE=1
            ;;
        --rebuild-components)
            BUILD_COMPONENTS=1
            BUILD_IMAGE=1
            ;;
        --components-only)
            BUILD_COMPONENTS=1
            BUILD_IMAGE=0
            ;;
        -q|--quiet)
            QUIET=1
            ;;
        --help|-h)
            echo "Usage: $0 [options]"
            echo ""
            echo "Default: package the JFFS2 image from the binaries already in"
            echo "skeleton/usr/bin/ (tracked in git)."
            echo ""
            echo "Options:"
            echo "  --rebuild-components   Rebuild boothold + nano, then package the image"
            echo "  --components-only      Rebuild boothold + nano, skip the image"
            echo "  --jffs2-only           Alias of the default (kept for flash scripts)"
            echo "  -q, --quiet            Suppress non-essential output"
            echo "  --help, -h             Show this help"
            echo ""
            echo "Rebuilt when --rebuild-components / --components-only is set:"
            echo "  boothold           Static helper to reboot into bootloader"
            echo "  nano               GNU nano editor (with vi symlink)"
            echo "  otbr-agent+ot-ctl  OpenThread Border Router (~30 min on first run)"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Checks required only for the image-creation stage
if [ "$BUILD_IMAGE" -eq 1 ]; then
    # Check that fakeroot is installed.
    # Errors go to stderr so they survive when this script is invoked with stdout
    # redirected to /dev/null (build_fullflash.sh -q, called by flash_install_rtl8196e.sh).
    if ! command -v fakeroot >/dev/null 2>&1; then
        echo "fakeroot is not installed" >&2
        echo "   Installation: sudo apt-get install fakeroot" >&2
        exit 1
    fi

    # Check that cvimg is available, build it if missing
    BUILD_ENV="${PROJECT_ROOT}/../1-Build-Environment/11-realtek-tools"
    CVIMG_TOOL="${BUILD_ENV}/bin/cvimg"
    if [ ! -f "$CVIMG_TOOL" ]; then
        echo "cvimg not found — building it..."
        if ! command -v gcc >/dev/null 2>&1; then
            echo "Error: gcc not found (needed to compile cvimg)." >&2
            echo "Install it with: sudo apt install gcc" >&2
            exit 1
        fi
        CVIMG_SRC="${BUILD_ENV}/cvimg/cvimg.c"
        if [ ! -f "$CVIMG_SRC" ]; then
            echo "Error: cvimg source not found at ${CVIMG_SRC}" >&2
            exit 1
        fi
        # Clear a dangling symlink left by the Docker entrypoint when reusing the
        # same workspace from the host (target /home/builder/... only exists in-container).
        [ -L "${BUILD_ENV}/bin" ] && [ ! -d "${BUILD_ENV}/bin" ] && rm -f "${BUILD_ENV}/bin"
        mkdir -p "${BUILD_ENV}/bin"
        gcc -std=c99 -Wall -O2 -D_GNU_SOURCE -o "$CVIMG_TOOL" "$CVIMG_SRC" || {
            echo "Error: failed to compile cvimg" >&2
            exit 1
        }
        echo "cvimg built."
    fi
fi

cd "${SCRIPT_DIR}"

log() { [ "$QUIET" -eq 0 ] && echo "$@" || true; }

# Build components if requested
if [ "$BUILD_COMPONENTS" -eq 1 ]; then
    echo "========================================="
    echo "  BUILDING USERDATA COMPONENTS"
    echo "========================================="
    echo "  boothold          reboot-to-bootloader helper"
    echo "  s40button         front-panel button daemon"
    echo "  keepalive         process supervisor (issue #109)"
    echo "  nano              editor (with vi symlink)"
    echo "  otbr-agent+ot-ctl OpenThread Border Router (~30 min on first run)"
    echo ""

    # Build boothold
    echo "========================================="
    echo "  BUILDING BOOTHOLD"
    echo "========================================="
    if [ -x "${SCRIPT_DIR}/boothold/build_boothold.sh" ]; then
        "${SCRIPT_DIR}/boothold/build_boothold.sh"
    else
        echo "Error: boothold/build_boothold.sh not found or not executable"
        exit 1
    fi
    echo ""

    # Build s40button
    echo "========================================="
    echo "  BUILDING S40BUTTON"
    echo "========================================="
    if [ -x "${SCRIPT_DIR}/s40button/build_s40button.sh" ]; then
        "${SCRIPT_DIR}/s40button/build_s40button.sh"
    else
        echo "Error: s40button/build_s40button.sh not found or not executable"
        exit 1
    fi
    echo ""

    # Build keepalive (process supervisor for otbr-agent, #109)
    echo "========================================="
    echo "  BUILDING KEEPALIVE"
    echo "========================================="
    if [ -x "${SCRIPT_DIR}/keepalive/build_keepalive.sh" ]; then
        "${SCRIPT_DIR}/keepalive/build_keepalive.sh"
    else
        echo "Error: keepalive/build_keepalive.sh not found or not executable"
        exit 1
    fi
    echo ""

    # Clean previous nano binaries, then rebuild
    rm -f "${INSTALL_DIR}/nano" "${INSTALL_DIR}/vi"

    # Build nano (creates vi symlink)
    echo "========================================="
    echo "  BUILDING NANO"
    echo "========================================="
    if [ -x "${SCRIPT_DIR}/nano/build_nano.sh" ]; then
        "${SCRIPT_DIR}/nano/build_nano.sh"
    else
        echo "Error: nano/build_nano.sh not found or not executable"
        exit 1
    fi
    echo ""

    # Build ot-br-posix (otbr-agent + ot-ctl)
    echo "========================================="
    echo "  BUILDING OT-BR-POSIX"
    echo "========================================="
    if [ -x "${SCRIPT_DIR}/ot-br-posix/build_otbr.sh" ]; then
        "${SCRIPT_DIR}/ot-br-posix/build_otbr.sh"
    else
        echo "Error: ot-br-posix/build_otbr.sh not found or not executable"
        exit 1
    fi
    echo ""

fi

# Stop here if the caller asked for components only
if [ "$BUILD_IMAGE" -eq 0 ]; then
    log "========================================="
    log "  USERDATA COMPONENTS READY"
    log "========================================="
    log ""
    log "Binaries staged in: ${INSTALL_DIR}"
    exit 0
fi

log "========================================="
log "  BUILDING USERDATA PARTITION"
log "========================================="
log ""

# Clean old images
rm -f userdata.raw.jffs2 userdata.jffs2 userdata.bin

# Use skeleton directory (callers can override via SKELETON_DIR env var)
SKELETON_DIR="${SKELETON_DIR:-${SCRIPT_DIR}/skeleton}"
if [ ! -d "$SKELETON_DIR" ]; then
    echo "skeleton directory not found"
    exit 1
fi

log "Binaries installed:"
if [ "$QUIET" -eq 0 ]; then
    ls -lh "$INSTALL_DIR" 2>/dev/null || echo "  (none)"
fi
log ""

# JFFS2 image creation. The factory MOES board has a 128 KiB label
# partition before userdata, unlike the 12 MiB reference-board layout.
# MOES geometry is confirmed by its stock boot log: offset 0x420000,
# size 0xBE0000, erase size 0x10000.
ERASEBLOCK_HEX=0x10000
case "${BOARD:-generic}" in
    moes|moes-nh-gwz1)
        PARTITION_OFFSET_HEX=0x420000
        PARTITION_SIZE_HEX=0xBE0000
        ;;
    generic|lidl|sengled-e39-g8c)
        PARTITION_OFFSET_HEX=0x400000
        PARTITION_SIZE_HEX=0xC00000
        ;;
    *)
        echo "Unsupported BOARD='${BOARD}' for userdata image geometry" >&2
        exit 1
        ;;
esac
PARTITION_SIZE=$((PARTITION_SIZE_HEX))
JFFS2_PAD=$((PARTITION_SIZE - 2))

log "Target board: ${BOARD:-generic}"
log "JFFS2 geometry: offset=${PARTITION_OFFSET_HEX}, size=${PARTITION_SIZE_HEX}, erase=${ERASEBLOCK_HEX}"
log "Generating big-endian JFFS2 (zlib-only), padded to ${JFFS2_PAD} bytes..."
# Kernel config enables JFFS2_ZLIB, not rtime/lzo/rubin.
fakeroot mkfs.jffs2 \
  -r "$SKELETON_DIR" \
  -o "${SCRIPT_DIR}/userdata.jffs2" \
  -e ${ERASEBLOCK_HEX} \
  -b \
  -n \
  --squash \
  --pad=${JFFS2_PAD} \
  -X zlib \
  -x rtime \
  -x lzo

log "JFFS2 image created"
log ""

# Convert to Realtek format. cvimg adds a 16-byte header and two
# checksum bytes; resulting burn length must fit the MTD partition.
log "Converting to RTL format (signature r6cr)..."
if [ "$QUIET" -eq 1 ]; then
    $CVIMG_TOOL \
        -i userdata.jffs2 \
        -o userdata.bin \
        -e 0x80c00000 \
        -b "$PARTITION_OFFSET_HEX" \
        -s r6cr >/dev/null
else
    $CVIMG_TOOL \
        -i userdata.jffs2 \
        -o userdata.bin \
        -e 0x80c00000 \
        -b "$PARTITION_OFFSET_HEX" \
        -s r6cr
fi

USERDATA_IMAGE_SIZE=$(stat -c%s userdata.bin 2>/dev/null || stat -f%z userdata.bin)
EXPECTED_IMAGE_SIZE=$((PARTITION_SIZE + 16))
if [ "$USERDATA_IMAGE_SIZE" -ne "$EXPECTED_IMAGE_SIZE" ]; then
    echo "ERROR: userdata.bin is ${USERDATA_IMAGE_SIZE} bytes; expected ${EXPECTED_IMAGE_SIZE} (16-byte header + exact MTD payload)" >&2
    exit 1
fi
HEADER_BURN_ADDR=$(od -An -N4 -j8 -tx1 userdata.bin | tr -d ' \n')
HEADER_PAYLOAD_LEN=$(od -An -N4 -j12 -tx1 userdata.bin | tr -d ' \n')
EXPECTED_BURN_ADDR=$(printf '%08x' $((PARTITION_OFFSET_HEX)))
EXPECTED_PAYLOAD_LEN=$(printf '%08x' "$PARTITION_SIZE")
if [ "$HEADER_BURN_ADDR" != "$EXPECTED_BURN_ADDR" ] || [ "$HEADER_PAYLOAD_LEN" != "$EXPECTED_PAYLOAD_LEN" ]; then
    echo "ERROR: cvimg header mismatch: burn=${HEADER_BURN_ADDR}, len=${HEADER_PAYLOAD_LEN}; expected burn=${EXPECTED_BURN_ADDR}, len=${EXPECTED_PAYLOAD_LEN}" >&2
    exit 1
fi
log "Validated userdata.bin: ${USERDATA_IMAGE_SIZE} bytes; burn=${HEADER_BURN_ADDR}, payload=${HEADER_PAYLOAD_LEN}"

# Remove intermediate file only after validation.
rm -f userdata.jffs2

log ""
log "========================================="
log "  BUILD SUMMARY"
log "========================================="
if [ "$BUILD_COMPONENTS" -eq 1 ] && [ "$QUIET" -eq 0 ]; then
    echo "  Components: boothold, nano (vi -> nano symlink), otbr-agent, ot-ctl"
fi
log ""
if [ "$QUIET" -eq 0 ]; then
    ls -lh userdata.bin
    echo ""
fi
log "Userdata image ready: userdata.bin ($(ls -lh userdata.bin | awk '{print $5}'))"
log ""
log "To flash: ./flash_userdata.sh"
