#!/bin/sh
# Runs under the shell started by the regular BusyBox initramfs.
mode=$1
check_guest() {
    test -x /bin/sh && test -r /proc/self/status && test -d /sys/kernel || return 1
    test -e /proc/self/ns/user && test -e /proc/self/ns/net || return 1
    # Allow async kernel driver probes (e.g. serio1) and clocksource watchdog to settle.
    sleep 2
    control=/proc/sys/user/max_user_namespaces
    initial=$(cat "$control") && test "$initial" -gt 0 || return 1
    case "$mode" in
        default) ;;
        restricted) echo 0 > "$control" || return 1 ;;
        *) return 1 ;;
    esac
    effective=$(cat "$control") || return 1
    printf 'NEXUS_POLICY %s %s %s\n' "$mode" "$initial" "$effective"
    test "$mode" = default || test "$effective" = 0 || return 1
    /nexus-policy-probe "$mode"
}
if check_guest; then
    echo "NEXUS_GUEST_PASS $mode"
else
    echo "NEXUS_GUEST_FAIL $mode"
fi
/bin/busybox reboot -f
