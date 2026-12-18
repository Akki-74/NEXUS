#!/bin/bash
# Automated multi-run QEMU benchmark harness for NEXUS Netfilter table create/delete.
# Collects per-run samples across isolated kernel variants in alternating order,
# fails non-zero on incomplete runs, and records full manifests + effective configs.

set -euo pipefail

BENCH_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${BENCH_DIR}/.." && pwd)"
ENV_DIR="${REPO_ROOT}/env"
# shellcheck source=env/lib/qemu_runner.sh
source "${ENV_DIR}/lib/qemu_runner.sh"

RUNS=5
ROUNDS=500
WARMUP=20
VARIANTS="baseline patched kasan patched-kasan"
INITRD="${ENV_DIR}/rootfs/initramfs.cpio.gz"
OUTPUT=""
TIMEOUT_SEC=120

while (( $# )); do
    case "$1" in
        --runs)     RUNS=$2; shift 2 ;;
        --rounds)   ROUNDS=$2; shift 2 ;;
        --warmup)   WARMUP=$2; shift 2 ;;
        --variants) VARIANTS=$2; shift 2 ;;
        --initrd)   INITRD=$2; shift 2 ;;
        --output)   OUTPUT=$2; shift 2 ;;
        *) echo "Usage: $0 [--runs N] [--rounds N] [--warmup N] [--variants \"v1 v2 ...\"] [--initrd FILE] [--output DIR]" >&2; exit 2 ;;
    esac
done

[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || { echo "[-] Invalid --runs" >&2; exit 2; }
[[ "$ROUNDS" =~ ^[1-9][0-9]*$ ]] || { echo "[-] Invalid --rounds" >&2; exit 2; }
[[ "$WARMUP" =~ ^[0-9]+$ ]] || { echo "[-] Invalid --warmup" >&2; exit 2; }

nexus_require_tools gcc make qemu-system-x86_64 cpio gzip timeout sha256sum awk python3 tr wc

read -r -a VAR_ARR <<< "$VARIANTS"
[ "${#VAR_ARR[@]}" -ge 1 ] || { echo "[-] Empty --variants list" >&2; exit 2; }

declare -A KERNEL_PATHS
declare -A KERNEL_MEMS
for v in "${VAR_ARR[@]}"; do
    kpath="${ENV_DIR}/kernel/bzImage-${v}"
    [ -r "$kpath" ] || { echo "[-] Missing kernel image: $kpath" >&2; exit 1; }
    nexus_verify_kernel_provenance "$REPO_ROOT" "$kpath" >/dev/null
    KERNEL_PATHS[$v]="$kpath"
    if [[ "$v" == *kasan* ]]; then
        KERNEL_MEMS[$v]="2G"
    else
        KERNEL_MEMS[$v]="512M"
    fi
done

if [ -z "$OUTPUT" ]; then
    mkdir -p "${REPO_ROOT}/results/benchmarks/runs"
    OUTPUT="$(mktemp -d "${REPO_ROOT}/results/benchmarks/runs/run-XXXXXXXX")"
else
    mkdir -p "$OUTPUT"
fi

echo "[*] Building static bench_netlink..."
make -C "$BENCH_DIR" clean >/dev/null
make -C "$BENCH_DIR" CFLAGS='-O2 -Wall -Wextra -Werror' >/dev/null
[ -x "${BENCH_DIR}/bench_netlink" ] || { echo "[-] bench_netlink binary missing" >&2; exit 1; }
[ -r "$INITRD" ] || { echo "[-] Missing initramfs: $INITRD" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/nexus-bench.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "${WORK}/stage"
cp "${BENCH_DIR}/bench_netlink" "${WORK}/stage/nexus-bench-netlink"
chmod +x "${WORK}/stage/nexus-bench-netlink"
tr -d '\r' < "${BENCH_DIR}/bench_guest.sh" > "${WORK}/stage/nexus-bench-guest"
chmod +x "${WORK}/stage/nexus-bench-guest"
nexus_pack_overlay "$INITRD" "${WORK}/stage" "${WORK}/guest.cpio.gz"

for v in "${VAR_ARR[@]}"; do
    nexus_copy_kernel_provenance "$REPO_ROOT" "${KERNEL_PATHS[$v]}" "$OUTPUT" "kernel" >/dev/null
done

echo 'run,variant,kernel_release,mem_setting,requested_cycles,completed_cycles,requested_ops,completed_ops,elapsed_sec,avg_cycle_us,avg_op_us,ops_per_sec' > "${OUTPUT}/samples.csv"

run_one() {
    local run_idx=$1
    local v=$2
    local kpath="${KERNEL_PATHS[$v]}"
    local mem="${KERNEL_MEMS[$v]}"
    local log="${OUTPUT}/${run_idx}-${v}.log"

    echo "[*] Run ${run_idx}/${RUNS} :: ${v} (mem=${mem})..."
    nexus_run_guest "$kpath" "${WORK}/guest.cpio.gz" "$mem" "$TIMEOUT_SEC" \
        "/bin/sh /nexus-bench-guest ${ROUNDS} ${WARMUP} ${v}" "$log"

    grep -Fq "=== NEXUS_BENCH_GUEST_END variant=${v} rc=0 ===" "$log" || {
        echo "[-] Guest benchmark failed or incomplete in ${log}" >&2
        exit 1
    }
    if grep -Fq "NEXUS_BENCH_FAIL" "$log"; then
        echo "[-] NEXUS_BENCH_FAIL recorded in ${log}" >&2
        exit 1
    fi

    local krel
    krel="$(awk '$1=="NEXUS_BENCH_UNAME" && NF==2 {print $2; exit}' "$log")"
    [ -n "$krel" ] || { echo "[-] Missing NEXUS_BENCH_UNAME marker in ${log}" >&2; exit 1; }
    awk -v r="$run_idx" -v v="$v" -v krel="$krel" -v mem="$mem" -v req_c="$ROUNDS" 'BEGIN{OFS=","}
        $1=="NEXUS_BENCH_PASS" && $2=="netfilter_table_create_delete" && NF==10 {
            if ($3 != req_c || $4 != req_c || $5 != $6) exit 2;
            print r, v, krel, mem, $3, $4, $5, $6, $7, $8, $9, $10;
            found++;
        }
        END { if (found != 1) exit 1; }' "$log" >> "${OUTPUT}/samples.csv"
}

n_vars=${#VAR_ARR[@]}
for ((r=1; r<=RUNS; r++)); do
    # Rotate starting offset each round to balance host scheduling drift across variants.
    offset=$(( (r - 1) % n_vars ))
    for ((k=0; k<n_vars; k++)); do
        idx=$(( (offset + k) % n_vars ))
        run_one "$r" "${VAR_ARR[$idx]}"
    done
done

python3 - "${OUTPUT}/samples.csv" "${OUTPUT}/summary.csv" "${ENV_DIR}/kernel" <<'PY'
import csv, os, statistics, sys

samples_path, summary_path, kernel_dir = sys.argv[1:4]
by_var = {}
order = []
with open(samples_path, newline="") as f:
    for row in csv.DictReader(f):
        v = row["variant"]
        if v not in by_var:
            by_var[v] = []
            order.append(v)
        by_var[v].append(row)

def iqr(vals):
    if len(vals) < 2:
        return 0.0
    s = sorted(vals)
    mid = len(s) // 2
    lo = s[:mid]
    hi = s[mid + (len(s) % 2):]
    return statistics.median(hi) - statistics.median(lo)

with open(summary_path, "w", newline="") as f:
    w = csv.writer(f)
    w.writerow([
        "variant", "runs", "mem_setting", "image_bytes",
        "median_op_us", "min_op_us", "max_op_us", "iqr_op_us",
        "median_cycle_us", "median_ops_sec"
    ])
    for v in order:
        rows = by_var[v]
        op_us = [float(r["avg_op_us"]) for r in rows]
        cyc_us = [float(r["avg_cycle_us"]) for r in rows]
        ops_s = [float(r["ops_per_sec"]) for r in rows]
        img_bytes = os.path.getsize(os.path.join(kernel_dir, f"bzImage-{v}"))
        w.writerow([
            v, len(rows), rows[0]["mem_setting"], img_bytes,
            f"{statistics.median(op_us):.2f}",
            f"{min(op_us):.2f}",
            f"{max(op_us):.2f}",
            f"{iqr(op_us):.2f}",
            f"{statistics.median(cyc_us):.2f}",
            f"{statistics.median(ops_s):.2f}",
        ])
PY

{
    echo "run_id=$(basename "$OUTPUT")"
    echo "timestamp_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "runs=${RUNS}"
    echo "rounds_per_run=${ROUNDS}"
    echo "warmup_cycles=${WARMUP}"
    echo "variants=${VARIANTS}"
    echo "qemu_version=$(qemu-system-x86_64 --version | head -n1)"
    echo "gcc_version=$(gcc --version | head -n1)"
    sha256sum "$INITRD" "${WORK}/guest.cpio.gz" "${BENCH_DIR}/bench_netlink" "${BENCH_DIR}/bench_netlink.c" "${BENCH_DIR}/bench_guest.sh" "$0"
    for v in "${VAR_ARR[@]}"; do
        sha256sum "${KERNEL_PATHS[$v]}"
    done
} > "${OUTPUT}/manifest.txt"

echo "[+] Benchmark complete: ${OUTPUT}"
cat "${OUTPUT}/summary.csv"
