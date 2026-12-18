#!/bin/bash
# NEXUS Isolated Kernel Variant Builde
# Builds a clean, isolated Linux v5.15.40 kernel image and records build
# provenance (source commit, patch hash, effective .config, image sha256, toolchain).
#
# Usage: bash env/kernel/build_variant.sh <baseline|kasan|patched|patched-kasan|all>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
KERNEL_VERSION="v5.15.40"
PINNED_SOURCE_COMMIT="ae766496dbd448eea2af4b3be8e2b2172ce38a79"
KERNEL_REPO="git://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git"
KERNEL_SRC="${SCRIPT_DIR}/linux-5.15.40"
PATCH_FILE="${REPO_ROOT}/patches/0002-linux-5.15-netfilter-fix.patch"
MANIFEST_DIR="${SCRIPT_DIR}/manifests"
JOBS="${NEXUS_BUILD_JOBS:-$(nproc)}"
SRC_COMMIT=""

usage() {
    echo "Usage: $0 <baseline|kasan|patched|patched-kasan|all>" >&2
    exit 2
}

ensure_prereqs() {
    local tool
    for tool in git tar make gcc ld patch sha256sum nproc; do
        command -v "$tool" >/dev/null || {
            echo "[-] Missing required tool: $tool" >&2
            exit 1
        }
    done
    if [ ! -d "${KERNEL_SRC}/.git" ]; then
        echo "[+] Cloning Linux kernel ${KERNEL_VERSION} into ${KERNEL_SRC}..."
        git clone --depth=1 --branch "${KERNEL_VERSION}" "${KERNEL_REPO}" "${KERNEL_SRC}"
    fi
    SRC_COMMIT="$(git -C "${KERNEL_SRC}" rev-parse --verify "${KERNEL_VERSION}^{commit}")" || {
        echo "[-] Failed to resolve ${KERNEL_VERSION}^{commit} in ${KERNEL_SRC}" >&2
        exit 1
    }
    if [ "${SRC_COMMIT}" != "${PINNED_SOURCE_COMMIT}" ]; then
        echo "[-] Resolved ${KERNEL_VERSION}^{commit}=${SRC_COMMIT}, expected ${PINNED_SOURCE_COMMIT}" >&2
        exit 1
    fi
}

require_config_option() {
    local cfg=$1 opt=$2
    if ! grep -Eq "^${opt}=y$" "$cfg"; then
        echo "[-] Missing required kernel option in effective config: ${opt}=y" >&2
        exit 1
    fi
}

build_one() {
    local variant=$1
    local use_kasan=false
    local use_patch=false

    case "$variant" in
        baseline) ;;
        kasan) use_kasan=true ;;
        patched) use_patch=true ;;
        patched-kasan) use_kasan=true; use_patch=true ;;
        *) usage ;;
    esac

    [ -r "${SCRIPT_DIR}/nexus_baseline.config" ] || {
        echo "[-] Missing ${SCRIPT_DIR}/nexus_baseline.config" >&2
        exit 1
    }
    if $use_kasan && [ ! -r "${SCRIPT_DIR}/nexus_kasan.config" ]; then
        echo "[-] Missing ${SCRIPT_DIR}/nexus_kasan.config" >&2
        exit 1
    fi
    if $use_patch && [ ! -r "${PATCH_FILE}" ]; then
        echo "[-] Missing patch file ${PATCH_FILE}" >&2
        exit 1
    fi

    local work src out
    work="$(mktemp -d "${TMPDIR:-/tmp}/nexus-build-${variant}.XXXXXX")"
    trap 'rm -rf "$work"' RETURN
    src="${work}/src"
    out="${work}/out"
    mkdir -p "$src" "$out" "${MANIFEST_DIR}"

    echo "[*] Exporting clean ${KERNEL_VERSION} (${SRC_COMMIT}) snapshot for '${variant}'..."
    git -C "${KERNEL_SRC}" archive "${SRC_COMMIT}" | tar -x -C "$src"
    # Prevent scripts/setlocalversion from marking exported builds -dirty or +.
    : > "${src}/.scmversion"

    local patch_sha="none"
    local patch_rel="none"
    if $use_patch; then
        echo "[+] Applying pinned 5.15 stable fix: $(basename "${PATCH_FILE}")..."
        patch -d "$src" -p1 --batch -s < "${PATCH_FILE}"
        patch_sha="$(sha256sum "${PATCH_FILE}" | awk '{print $1}')"
        patch_rel="patches/$(basename "${PATCH_FILE}")"
    fi

    local base_cfg_sha kasan_cfg_sha="none"
    base_cfg_sha="$(sha256sum "${SCRIPT_DIR}/nexus_baseline.config" | awk '{print $1}')"

    if $use_kasan; then
        echo "[+] Merging baseline + KASAN configs..."
        "${src}/scripts/kconfig/merge_config.sh" -m -O "$out" \
            "${SCRIPT_DIR}/nexus_baseline.config" \
            "${SCRIPT_DIR}/nexus_kasan.config" >/dev/null
        kasan_cfg_sha="$(sha256sum "${SCRIPT_DIR}/nexus_kasan.config" | awk '{print $1}')"
    else
        cp "${SCRIPT_DIR}/nexus_baseline.config" "${out}/.config"
    fi

    # Embed variant identity directly in kernel release string.
    if grep -q '^CONFIG_LOCALVERSION=' "${out}/.config"; then
        sed -i "s/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION=\"-nexus-${variant}\"/" "${out}/.config"
    else
        printf 'CONFIG_LOCALVERSION="-nexus-%s"\n' "$variant" >> "${out}/.config"
    fi

    make -C "$src" O="$out" olddefconfig >/dev/null

    require_config_option "${out}/.config" "CONFIG_NF_TABLES"
    require_config_option "${out}/.config" "CONFIG_USER_NS"
    require_config_option "${out}/.config" "CONFIG_NET_NS"
    require_config_option "${out}/.config" "CONFIG_SERIAL_8250_CONSOLE"
    if $use_kasan; then
        require_config_option "${out}/.config" "CONFIG_KASAN"
        require_config_option "${out}/.config" "CONFIG_SLUB_DEBUG"
    fi

    echo "[+] Building '${variant}' (${JOBS} jobs) in isolated workspace..."
    make -C "$src" O="$out" -j"${JOBS}" bzImage

    local built_img="${out}/arch/x86/boot/bzImage"
    [ -f "$built_img" ] || { echo "[-] Build failed for ${variant}" >&2; exit 1; }

    local dest_img="${SCRIPT_DIR}/bzImage-${variant}"
    local dest_cfg="${MANIFEST_DIR}/${variant}.config"
    local dest_manifest="${MANIFEST_DIR}/${variant}.manifest.txt"
    local img_tmp
    img_tmp="$(mktemp "${SCRIPT_DIR}/.bzImage-${variant}.XXXXXX")"
    cp "$built_img" "$img_tmp"
    chmod 755 "$img_tmp"
    mv -f "$img_tmp" "$dest_img"
    cp "${out}/.config" "$dest_cfg"

    local build_ts img_bytes img_sha cfg_sha krel
    build_ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    img_bytes="$(wc -c < "$dest_img" | tr -d ' ')"
    img_sha="$(sha256sum "$dest_img" | awk '{print $1}')"
    cfg_sha="$(sha256sum "$dest_cfg" | awk '{print $1}')"
    krel="$(cat "${out}/include/config/kernel.release" 2>/dev/null || echo unknown)"

    cat > "$dest_manifest" <<EOF
variant=${variant}
build_timestamp_utc=${build_ts}
source_tag=${KERNEL_VERSION}
source_commit=${SRC_COMMIT}
source_export=git-archive-pinned-commit
kernel_release=${krel}
kasan_enabled=${use_kasan}
patch_applied=${use_patch}
patch_file=${patch_rel}
patch_sha256=${patch_sha}
baseline_config_sha256=${base_cfg_sha}
kasan_config_sha256=${kasan_cfg_sha}
effective_config_file=env/kernel/manifests/${variant}.config
effective_config_sha256=${cfg_sha}
image_file=env/kernel/bzImage-${variant}
image_bytes=${img_bytes}
image_sha256=${img_sha}
gcc_version=$(gcc --version | head -n1)
ld_version=$(ld --version | head -n1)
EOF

    echo "[+] Built ${dest_img} (${img_bytes} bytes, release ${krel})"
    echo "[+] Saved manifest: ${dest_manifest}"
    trap - RETURN
    rm -rf "$work"
}

[ $# -eq 1 ] || usage
ensure_prereqs

if [ "$1" = "all" ]; then
    for v in baseline kasan patched patched-kasan; do
        build_one "$v"
    done
else
    build_one "$1"
fi
