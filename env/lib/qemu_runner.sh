#!/bin/bash
# Shared QEMU guest runner and provenance manifest helpers for NEXUS.

nexus_require_tools() {
    local tool
    for tool in "$@"; do
        command -v "$tool" >/dev/null || {
            echo "[-] Missing required program: $tool" >&2
            return 1
        }
    done
}

# Build a temporary initramfs by appending everything inside stage_dir onto base_initrd.
nexus_pack_overlay() {
    local base_initrd=$1
    local stage_dir=$2
    local out_initrd=$3
    local overlay="${out_initrd}.overlay.gz"

    (
        cd "$stage_dir"
        find . -mindepth 1 -printf '%P\n' | sort | cpio -o -H newc --quiet | gzip -n
    ) > "$overlay"
    cat "$base_initrd" "$overlay" > "$out_initrd"
    rm -f "$overlay"
}

# Locate and copy kernel build manifest + effective .config when available.
nexus_copy_kernel_provenance() {
    local repo_root=$1
    local kernel_path=$2
    local out_dir=$3
    local prefix=${4:-kernel}

    local kbase variant mdir kmanifest kcfg
    kbase="$(basename "$kernel_path")"
    variant="${kbase#bzImage-}"
    mdir="${repo_root}/env/kernel/manifests"
    kmanifest="${mdir}/${variant}.manifest.txt"
    kcfg="${mdir}/${variant}.config"

    if [ "$kbase" != "$variant" ] && [ -r "$kmanifest" ] && [ -r "$kcfg" ]; then
        cp "$kmanifest" "${out_dir}/${prefix}-${variant}.manifest.txt"
        cp "$kcfg" "${out_dir}/${prefix}-${variant}.config"
        echo "${out_dir}/${prefix}-${variant}.manifest.txt"
    else
        echo "unavailable"
    fi
}

# Launch QEMU, wait for BusyBox prompt, run guest_cmd, and normalize serial log.
# Fails non-zero on timeout, QEMU error, missing shell prompt, or Kernel panic.
nexus_run_guest() {
    local kernel_path=$1
    local initrd_path=$2
    local mem=$3
    local timeout_sec=$4
    local guest_cmd=$5
    local log_path=$6

    local fifo raw_log pid rc=0 injected=false
    fifo="$(mktemp -u "${TMPDIR:-/tmp}/nexus-fifo.XXXXXX")"
    raw_log="${log_path}.raw"
    mkfifo "$fifo"
    exec 3<>"$fifo"

    timeout -k 3 "$timeout_sec" \
        qemu-system-x86_64 \
            -accel tcg -smp 1 -m "$mem" \
            -display none -serial stdio -monitor none -no-reboot -nic none \
            -kernel "$kernel_path" \
            -initrd "$initrd_path" \
            -append "console=ttyS0 nokaslr rdinit=/init panic=1" \
        <&3 3>&- > "$raw_log" 2>&1 &
    pid=$!

    while kill -0 "$pid" 2>/dev/null; do
        if grep -sFq 'NEXUS Kernel Research Environment' "$raw_log" && \
           grep -sFq '/ # ' "$raw_log"; then
            printf '%s\n' "$guest_cmd" >&3
            injected=true
            break
        fi
        sleep 0.1
    done

    wait "$pid" || rc=$?
    exec 3>&-
    rm -f "$fifo"

    if [ -f "$raw_log" ]; then
        tr -d '\r' < "$raw_log" > "$log_path"
        rm -f "$raw_log"
    fi

    if ! $injected; then
        echo "[-] Guest shell prompt '/ # ' never appeared (QEMU rc=$rc). See $log_path" >&2
        return 1
    fi
    if [ "$rc" -ne 0 ]; then
        echo "[-] QEMU exited non-zero or timed out (rc=$rc). See $log_path" >&2
        return 1
    fi
    if grep -Fq 'Kernel panic' "$log_path"; then
        echo "[-] Guest kernel panic detected. See $log_path" >&2
        return 1
    fi
    return 0
}
