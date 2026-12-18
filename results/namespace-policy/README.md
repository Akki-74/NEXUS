# Guest namespace policy experiment

The isolated build `5.15.40-nexus-patched` (`bzImage-patched`, sha256 `ee763b27...`) and BusyBox initramfs (`initramfs.cpio.gz`) booted ten times across five alternating pairs in QEMU 6.2 using one TCG vCPU and `512M` RAM. This experiment evaluates a runtime `user.max_user_namespaces=0` quota on that patched build. The [manifest](patched-policy-v2/manifest.txt) records the run hashes and launch arguments alongside [kernel-patched.manifest.txt](patched-policy-v2/kernel-patched.manifest.txt) and [kernel-patched.config](patched-policy-v2/kernel-patched.config). Full guest serial logs sit beside the [ten raw observations](patched-policy-v2/samples.csv).

| Guest observation | Default policy | Restricted policy (`max_user_namespaces=0`) |
| --- | ---: | ---: |
| Effective `user.max_user_namespaces` | 1929 | 0 |
| Ordinary `fork` + `waitpid` as UID 65534 | 5/5 succeeded | 5/5 succeeded |
| `unshare(CLONE_NEWUSER \| CLONE_NEWNET)` as UID 65534 | 5/5 succeeded (`errno=0`) | 5/5 denied (`ENOSPC`, `errno=28`) |
| Median time per `getpid` syscall (`100,000` calls after `10,000` warmup) | 391.84 ns | 415.06 ns |
| Min–max range (IQR) across 5 boots | 349.16–416.14 ns (58.17 ns) | 272.86–1,593.49 ns (741.77 ns) |

## Security–compatibility–cost trade-off

- **Intended restriction holds**: Setting `user.max_user_namespaces=0` blocked unprivileged `unshare(CLONE_NEWUSER | CLONE_NEWNET)` in 5/5 restricted boots (`ENOSPC`).
- **Affected vs. unaffected workloads**: Ordinary unprivileged subprocess execution (`fork` + `waitpid` as UID `65534`) succeeded in 5/5 boots under both policies. Any unprivileged workload that depends on creating private user+network namespaces (such as rootless containers or network-isolated sandboxes) is blocked.
- **Measured syscall timing and clocksource note**: Each boot waited 2 seconds post-shell before probing (`sleep 2`) and warmed `10,000` `SYS_getpid` calls prior to timing `100,000` calls. Across 5 boots per setting, median `getpid` time was `391.84 ns` (default, range `349.16–416.14 ns`) vs. `415.06 ns` (restricted, range `272.86–1,593.49 ns`). Because the `restricted` runs span `272.86–1,593.49 ns`—with the `1,593.49 ns` reading in `3-restricted.log` coinciding with QEMU TCG's clocksource watchdog switching `tsc -> hpet`—the timing data is too variable under TCG to establish a policy cost.

## Running the checks

From the project root on Linux or WSL with `gcc` (with static libc), `qemu-system-x86_64`, `cpio`, `gzip`, and GNU coreutils installed:

```sh
bash env/test_namespaces.sh
bash env/test_namespaces.sh --experiment --pairs 5
```

The first command verifies one default-policy guest ([latest smoke run](smoke-release1/1-default.log)). The second launches alternating pairs in separate disposable guests, failing on timeout (90s), missing `/ # ` prompt, panic, or missing `NEXUS_GUEST_PASS` / `NEXUS_PROBE` markers.
