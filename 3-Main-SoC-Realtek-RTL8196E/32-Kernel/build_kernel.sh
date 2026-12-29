#!/bin/bash
# build_kernel.sh — Build the gateway kernel for the RTL8196E.
#
# Every kernel line comes from the platform repository rtl8196e-linux
# (revision pinned in ../../platform.pin), built with this firmware's own
# settings: config-<line>-realtek.txt, I-MEM policies and text layouts from
# scripts/imem/, cvimg, and the release stamp from ../VERSION.
#
# Usage (unchanged):
#   ./build_kernel.sh                        # 6.18 / lidl → kernel-img/lidl/kernel-6.18.img
#   KERNEL=7.3 ./build_kernel.sh             # 7.3 line → kernel-img/lidl/kernel-7.3.img
#   BOARD=sengled-e39-g8c ./build_kernel.sh  # Sengled G4 devicetree
#   ./build_kernel.sh clean | menuconfig | olddefconfig | vmlinux
#
#   PLATFORM_SRC=<dir>   checkout of rtl8196e-linux to build from. Unset: the
#                        pinned commit is fetched into ../../.platform/ (from
#                        PLATFORM_URL, else the url= of ../../platform.pin) and
#                        reused by later builds.
#   PLATFORM_URL=<url>   where to fetch it from instead of platform.pin's url=
#                        (a mirror, or a local clone).
#   PLATFORM_UNPINNED=1  accept a PLATFORM_SRC whose HEAD is not the pinned
#                        commit, or has uncommitted changes (development only).
#
# Every other variable (KERNEL, BOARD, BUILD_TAG, IMEM_*, TEXT_LAYOUT_*,
# EXPECT_IN_VMLINUX, KERNEL_MIRROR, …) is passed through to the platform's
# kernel/build_kernel.sh; see its --help.

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
KERNEL="${KERNEL:-6.18}"
BOARD="${BOARD:-lidl}"

# ── Platform source and pin (lib/platform.sh) ─────────────────────────────
. "${PROJECT_ROOT}/lib/platform.sh"
platform_resolve || exit 1

# ── MOES/platform patches (kept in this firmware repository) ──────────────
# Never modify the pinned platform checkout: make a clean work copy and apply
# reviewed patches there. The upstream pin remains reproducible and untouched.
PLATFORM_PATCH_DIR="${SCRIPT_DIR}/platform-patches"
if [ -d "${PLATFORM_PATCH_DIR}" ] && find "${PLATFORM_PATCH_DIR}" -maxdepth 1 -type f -name '*.patch' -print -quit | grep -q .; then
    PLATFORM_WORK="${PROJECT_ROOT}/.platform-work/rtl8196e-linux-${PLATFORM_COMMIT}"
    echo "Preparing patched platform worktree: ${PLATFORM_WORK}"
    rm -rf "${PLATFORM_WORK}"
    mkdir -p "${PLATFORM_WORK}"
    git -C "${PLATFORM_SRC}" archive "${PLATFORM_COMMIT}" | tar -x -C "${PLATFORM_WORK}"
    for platform_patch in "${PLATFORM_PATCH_DIR}"/*.patch; do
        [ -f "$platform_patch" ] || continue
        echo "Applying platform patch: $(basename "$platform_patch")"
        git -C "${PLATFORM_WORK}" apply --check "$platform_patch"
        git -C "${PLATFORM_WORK}" apply "$platform_patch"
    done
    PLATFORM_SRC="${PLATFORM_WORK}"
    export PLATFORM_SRC
    echo "Platform patches applied; pinned source remains unchanged."
fi

# Resolve the build script only after PLATFORM_SRC points at the patched copy.
PLATFORM_BUILD="${PLATFORM_SRC}/kernel/build_kernel.sh"
[ -x "$PLATFORM_BUILD" ] || { echo "ERROR: no kernel/build_kernel.sh in $PLATFORM_SRC" >&2; exit 1; }

# Verify that the patched platform script actually knows the requested board.
# This defensive check also makes a stale/misapplied platform patch obvious.
if [ "$BOARD" = "moes-nh-gwz1" ]; then
    if ! grep -q 'moes-nh-gwz1)' "$PLATFORM_BUILD"; then
        echo "Adding MOES board selector to patched platform script."
        sed -i '/sengled-e39-g8c) BOARD_DTB_SYM=/a\    moes-nh-gwz1) BOARD_DTB_SYM="CONFIG_DTB_RTL8196E_MOES_NH_GWZ1" ;;' "$PLATFORM_BUILD"
        sed -i 's/known boards: lidl, sengled-e39-g8c)/known boards: lidl, sengled-e39-g8c, moes-nh-gwz1)/' "$PLATFORM_BUILD"
    fi
    echo "MOES selector in platform script:"
    grep -n -A3 -B2 'moes-nh-gwz1)' "$PLATFORM_BUILD"
    grep -q 'moes-nh-gwz1)' "$PLATFORM_BUILD" || {
        echo "ERROR: MOES selector is still missing from $PLATFORM_BUILD" >&2
        exit 1
    }
fi


# ── cvimg (gateway tool: also used by the bootloader, rootfs and userdata) ─
BUILD_ENV="${PROJECT_ROOT}/1-Build-Environment/11-realtek-tools"
DOCKER_TOOLS="/home/builder/realtek-tools"
CVIMG=""
for dir in "$DOCKER_TOOLS" "$BUILD_ENV"; do
    [ -x "${dir}/bin/cvimg" ] && CVIMG="${dir}/bin/cvimg" && break
done
if [ -z "$CVIMG" ] && [ -f "${BUILD_ENV}/cvimg/cvimg.c" ]; then
    command -v gcc >/dev/null 2>&1 || { echo "Error: gcc not found (needed to compile cvimg)." >&2; exit 1; }
    echo "cvimg not found — building it..."
    [ -L "${BUILD_ENV}/bin" ] && [ ! -d "${BUILD_ENV}/bin" ] && rm -f "${BUILD_ENV}/bin"
    mkdir -p "${BUILD_ENV}/bin"
    gcc -std=c99 -Wall -O2 -D_GNU_SOURCE -o "${BUILD_ENV}/bin/cvimg" "${BUILD_ENV}/cvimg/cvimg.c"
    CVIMG="${BUILD_ENV}/bin/cvimg"
fi

# ── This firmware's settings ──────────────────────────────────────────────
# Release stamp: `uname -r` reads e.g. 6.18.70-rtl8196e-v4.9.2, so the kernel
# partition self-identifies after a kernel-only reflash.
FW_VERSION="$(head -n1 "${SCRIPT_DIR}/../VERSION" 2>/dev/null)"
export KERNEL BOARD CVIMG
export KCONFIG_FILE="${KCONFIG_FILE:-${SCRIPT_DIR}/config-${KERNEL}-realtek.txt}"

# The MOES switch uses two VLAN-backed netdevs. Enable the second interface
# only for this board, without changing Lidl or Sengled build configurations.
if [ "$BOARD" = "moes-nh-gwz1" ]; then
    MOES_KCONFIG="${PROJECT_ROOT}/.platform-work/config-${KERNEL}-moes-${PLATFORM_COMMIT}.txt"
    mkdir -p "$(dirname "$MOES_KCONFIG")"
    cp "$KCONFIG_FILE" "$MOES_KCONFIG"
    if ! grep -q '^CONFIG_RTL8196E_ETH_MULTI_IFACE=y$' "$MOES_KCONFIG"; then
        printf '\nCONFIG_RTL8196E_ETH_MULTI_IFACE=y\n' >> "$MOES_KCONFIG"
    fi
    export KCONFIG_FILE="$MOES_KCONFIG"
fi

    # The shipped 6.18.70 I-MEM policy was benchmarked for the stock
    # single-interface board and fills all 15,872 usable bytes. MOES adds a
    # second netdev and has a different text layout. Do not reuse that policy:
    # build with an empty I-MEM window until a MOES-specific policy is measured.
    export IMEM_POLICY_DISABLE=1
    export IMEM_EMPTY=1
    export TEXT_LAYOUT_DISABLE=1
fi

export IMEM_POLICY_DIR="${IMEM_POLICY_DIR:-${SCRIPT_DIR}/scripts/imem/policies}"
export TEXT_LAYOUT_ROOT="${TEXT_LAYOUT_ROOT:-${SCRIPT_DIR}/scripts/imem/layouts}"
export TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-${PROJECT_ROOT}/x-tools/mips-lexra-linux-musl}"
# The toolchain recipe is the platform's, for the kernel and for the rest of
# this firmware alike: the platform's build checks the toolchain against it.
export LOCALVERSION_BASE="-rtl8196e${FW_VERSION:+-v${FW_VERSION}}"
export BUILD_ROOT="${BUILD_ROOT:-${SCRIPT_DIR}}"
export IMAGE_OUT="${IMAGE_OUT:-${SCRIPT_DIR}/kernel-img/${BOARD}/kernel-${KERNEL}.img}"

echo "Platform:    $PLATFORM_SRC @ ${PLATFORM_COMMIT}"
"$PLATFORM_BUILD" "$@"

case " $* " in
    *" menuconfig "*|*" olddefconfig "*|*" vmlinux "*|*" no-package "*|*" --help "*|*" -h "*) ;;
    *)
        if [ "$BOARD" = "lidl" ] && [ "$KERNEL" = "6.18" ]; then
            echo "Flash with:  ./flash_kernel.sh"
        else
            echo "Flash with:  BOARD=${BOARD} KERNEL=${KERNEL} ./flash_kernel.sh"
        fi
        ;;
esac
