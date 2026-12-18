#!/usr/bin/env bash
# By default check one patched guest. --experiment boots paired guests and
# changes only the guest-local user namespace quota. All input images are read-only.
set -euo pipefail

env_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$env_dir/.." && pwd)"
# shellcheck source=env/lib/qemu_runner.sh
source "$env_dir/lib/qemu_runner.sh"

experiment=false
pairs=3
kernel="$env_dir/kernel/bzImage-patched"
initrd="$env_dir/rootfs/initramfs.cpio.gz"
output=""
mem="512M"

while (( $# )); do
    case "$1" in
        --experiment) experiment=true; shift ;;
        --kernel) kernel=$2; shift 2 ;;
        --initrd) initrd=$2; shift 2 ;;
        --output) output=$2; shift 2 ;;
        --pairs) pairs=$2; shift 2 ;;
        *) echo "Usage: $0 [--experiment] [--pairs N] [--output NEW_DIR] [--kernel IMAGE] [--initrd FILE]" >&2; exit 2 ;;
    esac
done

[[ $pairs =~ ^[1-9][0-9]*$ ]] || { echo "Invalid pair count" >&2; exit 2; }
[[ -r "$kernel" && -r "$initrd" ]] || { echo "Missing kernel or guest initramfs" >&2; exit 1; }
nexus_require_tools gcc qemu-system-x86_64 cpio gzip timeout sha256sum awk grep tr wc
nexus_verify_kernel_provenance "$repo_root" "$kernel" >/dev/null

if [[ "$kernel" == *kasan* ]]; then
    mem="2G"
fi

if [[ -z $output ]]; then
    mkdir -p "$repo_root/results/namespace-policy"
    output="$(mktemp -d "$repo_root/results/namespace-policy/run-XXXXXXXX")"
else
    mkdir -p "$(dirname "$output")"
    mkdir "$output"
fi
echo "Run directory: $output"

work="$(mktemp -d "${TMPDIR:-/tmp}/nexus-smoke.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/stage"
gcc -static -std=c11 -O2 -Wall -Wextra -Werror "$env_dir/namespace_policy_probe.c" -o "$work/stage/nexus-policy-probe"
tr -d '\r' < "$env_dir/namespace_policy_guest.sh" > "$work/stage/nexus-smoke"
chmod +x "$work/stage/nexus-smoke"
nexus_pack_overlay "$initrd" "$work/stage" "$work/guest.cpio.gz"

prov_path="$(nexus_copy_kernel_provenance "$repo_root" "$kernel" "$output" "kernel")"

{
    echo "run_id=$(basename "$output")"
    echo "experiment=$experiment"
    echo "kernel_provenance=$(basename "$prov_path")"
    qemu-system-x86_64 --version | head -1
    gcc -dumpfullversion
    printf 'qemu-system-x86_64 -accel tcg -smp 1 -m %s -display none -serial stdio -monitor none -no-reboot -nic none -kernel %q -initrd %q -append %q\n' \
        "$mem" "$kernel" "$work/guest.cpio.gz" "console=ttyS0 nokaslr rdinit=/init panic=1"
    sha256sum "$kernel" "$initrd" "$work/guest.cpio.gz" "$work/stage/nexus-policy-probe" \
        "$env_dir/namespace_policy_probe.c" "$env_dir/namespace_policy_guest.sh" "$0"
} > "$output/manifest.txt"
echo 'pair,policy,uid,syscall_count,getpid_ns_per_call,unshare_errno' > "$output/samples.csv"

run_guest() {
    local pair=$1 mode=$2 log="$output/$1-$2.log"
    nexus_run_guest "$kernel" "$work/guest.cpio.gz" "$mem" 90 \
        "/bin/sh /nexus-smoke $mode" "$log"

    if ! grep -Fxq "NEXUS_GUEST_PASS $mode" "$log" || grep -Eq 'NEXUS_GUEST_FAIL' "$log"; then
        echo "Missing successful guest check. See $log" >&2
        return 1
    fi
    awk -v n="$pair" -v mode="$mode" 'BEGIN {OFS=","}
        $1=="NEXUS_PROBE" && $2==mode && NF==6 {print n,$2,$3,$4,$5,$6; found++}
        END {if(found!=1) exit 1}' "$log" >> "$output/samples.csv"
}

if $experiment; then
    for ((pair=1; pair<=pairs; pair++)); do
        if ((pair % 2)); then order=(default restricted); else order=(restricted default); fi
        for mode in "${order[@]}"; do run_guest "$pair" "$mode"; done
    done
else
    run_guest 1 default
fi
cat "$output/samples.csv"
