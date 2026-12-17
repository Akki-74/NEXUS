#!/bin/bash
# Matched KASAN before/after diagnostic verification for CVE-2022-32250.
# Runs the same guest trigger binary inside identical KASAN VM configurations on
# bzImage-kasan (unpatched) and bzImage-patched-kasan (5.15 stable fix), saving
# full serial logs, effective .configs, and build manifests side-by-side.

set -euo pipefail

ENV_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${ENV_DIR}/.." && pwd)"
# shellcheck source=env/lib/qemu_runner.sh
source "${ENV_DIR}/lib/qemu_runner.sh"

UNPATCHED_KERNEL="${ENV_DIR}/kernel/bzImage-kasan"
PATCHED_KERNEL="${ENV_DIR}/kernel/bzImage-patched-kasan"
INITRD="${ENV_DIR}/rootfs/initramfs.cpio.gz"
OUTPUT="${REPO_ROOT}/results/traces/matched-kasan-comparison"
MEM="2G"
TIMEOUT_SEC=120

while (( $# )); do
    case "$1" in
        --unpatched) UNPATCHED_KERNEL=$2; shift 2 ;;
        --patched)   PATCHED_KERNEL=$2; shift 2 ;;
        --initrd)    INITRD=$2; shift 2 ;;
        --output)    OUTPUT=$2; shift 2 ;;
        --mem)       MEM=$2; shift 2 ;;
        *) echo "Usage: $0 [--unpatched IMG] [--patched IMG] [--initrd FILE] [--output DIR] [--mem 2G]" >&2; exit 2 ;;
    esac
done

nexus_require_tools qemu-system-x86_64 cpio gzip timeout sha256sum awk grep tr

for f in "$UNPATCHED_KERNEL" "$PATCHED_KERNEL" "$INITRD" "${ENV_DIR}/kasan_compare_guest.sh"; do
    [ -r "$f" ] || { echo "[-] Missing required file: $f" >&2; exit 1; }
done

mkdir -p "$OUTPUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nexus-kasan-cmp.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "${WORK}/stage"
tr -d '\r' < "${ENV_DIR}/kasan_compare_guest.sh" > "${WORK}/stage/nexus-kasan-compare"
chmod +x "${WORK}/stage/nexus-kasan-compare"
nexus_pack_overlay "$INITRD" "${WORK}/stage" "${WORK}/guest.cpio.gz"

UNPATCHED_PROV="$(nexus_copy_kernel_provenance "$REPO_ROOT" "$UNPATCHED_KERNEL" "$OUTPUT" "kernel")"
PATCHED_PROV="$(nexus_copy_kernel_provenance "$REPO_ROOT" "$PATCHED_KERNEL" "$OUTPUT" "kernel")"

if [ "$UNPATCHED_PROV" = "unavailable" ] || [ "$PATCHED_PROV" = "unavailable" ]; then
    echo "[-] Missing kernel build manifests or effective .configs in env/kernel/manifests/" >&2
    exit 1
fi

echo "[*] Running matched KASAN comparison into ${OUTPUT}..."
nexus_run_guest "$UNPATCHED_KERNEL" "${WORK}/guest.cpio.gz" "$MEM" "$TIMEOUT_SEC" \
    "/bin/sh /nexus-kasan-compare unpatched-kasan" \
    "${OUTPUT}/unpatched-kasan.log"

nexus_run_guest "$PATCHED_KERNEL" "${WORK}/guest.cpio.gz" "$MEM" "$TIMEOUT_SEC" \
    "/bin/sh /nexus-kasan-compare patched-kasan" \
    "${OUTPUT}/patched-kasan.log"

verify_log() {
    local label=$1 log=$2
    grep -Fq "NEXUS_COMPARE_DONE ${label} " "$log" || {
        echo "[-] Missing completion marker in ${log}" >&2
        return 1
    }
    if grep -Fq "NEXUS_COMPARE_FAIL ${label}" "$log"; then
        echo "[-] Guest failure marker in ${log}" >&2
        return 1
    fi
}

verify_log "unpatched-kasan" "${OUTPUT}/unpatched-kasan.log"
verify_log "patched-kasan" "${OUTPUT}/patched-kasan.log"

grep -Fq "BUG: KASAN: use-after-free" "${OUTPUT}/unpatched-kasan.log" || {
    echo "[-] Expected KASAN use-after-free report missing in unpatched-kasan.log" >&2
    exit 1
}

if grep -Eq 'BUG: KASAN:|WARNING:|Oops:' "${OUTPUT}/patched-kasan.log"; then
    echo "[-] Unexpected sanitizer error or kernel warning in patched-kasan.log" >&2
    exit 1
fi

grep -Fq "taint_after=0" "${OUTPUT}/patched-kasan.log" || {
    echo "[-] Expected clean taint_after=0 in patched-kasan.log" >&2
    exit 1
}

grep -Fq -- "-95 (Operation not supported)" "${OUTPUT}/patched-kasan.log" || {
    echo "[-] Expected -EOPNOTSUPP (-95) rejection missing in patched-kasan.log" >&2
    exit 1
}

TRIGGER_SHA="unavailable"
if [ -r "${REPO_ROOT}/exploit/trigger" ]; then
    TRIGGER_SHA="$(sha256sum "${REPO_ROOT}/exploit/trigger" | awk '{print $1}')"
fi

{
    echo "run_id=$(basename "$OUTPUT")"
    echo "timestamp_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "qemu_version=$(qemu-system-x86_64 --version | head -n1)"
    echo "qemu_args=-accel tcg -smp 1 -m ${MEM} -display none -serial stdio -monitor none -no-reboot -nic none -append console=ttyS0 nokaslr rdinit=/init panic=1"
    echo "trigger_sha256=${TRIGGER_SHA}"
    echo "unpatched_manifest=$(basename "$UNPATCHED_PROV")"
    echo "patched_manifest=$(basename "$PATCHED_PROV")"
    sha256sum "$UNPATCHED_KERNEL" "$PATCHED_KERNEL" "$INITRD" "${WORK}/guest.cpio.gz" "${ENV_DIR}/kasan_compare_guest.sh" "$0"
    echo "unpatched_kasan_uaf_detected=true"
    echo "patched_kasan_clean=true"
} > "${OUTPUT}/manifest.txt"

echo "[+] Matched KASAN diagnostic comparison PASSED."
echo "[+] Unpatched log : ${OUTPUT}/unpatched-kasan.log"
echo "[+] Patched log   : ${OUTPUT}/patched-kasan.log"
echo "[+] Manifest      : ${OUTPUT}/manifest.txt"
