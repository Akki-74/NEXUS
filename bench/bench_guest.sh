#!/bin/sh
rounds=${1:-500}
warmup=${2:-20}
variant=${3:-unknown}

echo "=== NEXUS_BENCH_GUEST_START variant=$variant rounds=$rounds warmup=$warmup ==="
printf 'NEXUS_BENCH_UNAME %s\n' "$(uname -r)"
if [ ! -x /nexus-bench-netlink ]; then
    echo "NEXUS_BENCH_FAIL missing_binary"
    /bin/busybox reboot -f
fi

# Give kernel async init (e.g. serio mouse probe) a moment to settle before timing.
sleep 2

/nexus-bench-netlink --rounds "$rounds" --warmup "$warmup"
rc=$?
echo "=== NEXUS_BENCH_GUEST_END variant=$variant rc=$rc ==="
/bin/busybox reboot -f
