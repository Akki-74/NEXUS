#!/bin/sh
label=${1:-unknown}
echo "=== NEXUS_COMPARE_START $label ==="
uname -a
cat /proc/version
if [ ! -x /bin/trigger ]; then
    echo "NEXUS_COMPARE_FAIL $label missing_trigger"
    /bin/busybox reboot -f
fi

taint_before=$(cat /proc/sys/kernel/tainted)
/bin/trigger
rc=$?
# Allow workqueue teardown (nf_tables_trans_destroy_work) to flush to ring buffer.
sleep 1
taint_after=$(cat /proc/sys/kernel/tainted)

echo "=== NEXUS_TRIGGER_EXIT $label rc=$rc taint_before=$taint_before taint_after=$taint_after ==="
echo "=== NEXUS_DMESG_BEGIN $label ==="
dmesg -s 262144 2>/dev/null || dmesg
echo "=== NEXUS_DMESG_END $label ==="
echo "NEXUS_COMPARE_DONE $label rc=$rc taint_after=$taint_after"
/bin/busybox reboot -f
