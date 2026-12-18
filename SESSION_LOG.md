# NEXUS Project - Session Log

**Project Goal**: Educational kernel exploitation research focused on CVE-2022-32250 (netfilter UAF)  
**Primary Target Kernel**: Upstream Linux v5.15.40 unpatched  

---

## Session 1: 2026-08-28
### Progress
- ✅ Project repository structure initialized.
- ✅ Implementation plan locked around Linux v5.15.40 & CVE-2022-32250.
- ✅ Cloned kernel source: `linux-5.15.40` from kernel.org stable tree.
- ✅ Initial baseline config `nexus_baseline.config` created.
- ✅ **Baseline kernel built successfully!** (`bzImage` ~3.7 MB).

---

## Session 2: 2026-08-29 (Part 1)
### Progress
- ✅ QEMU installed in WSL2 (`qemu-system-x86`).
- ✅ Created `run_qemu.sh` and `test_kernel.sh` scripts.
- ✅ **Diagnosed blank screen issue**: Added `CONFIG_SERIAL_8250=y` and `CONFIG_SERIAL_8250_CONSOLE=y` to config.
- ✅ Confirmed serial console output working (reached expected VFS rootfs panic).
- ✅ Created BusyBox initramfs builder `build_initramfs.sh`.
- ✅ Enabled initramfs support in kernel config (`CONFIG_BLK_DEV_INITRD=y`, `CONFIG_RD_GZIP=y`, `CONFIG_DEVTMPFS=y`).
- ✅ Rebuilt kernel `bzImage` with initramfs config options enabled.

---

## Session 3: 2026-08-29 (Part 2 - Current Session)
### Progress
- ✅ **Fixed initramfs cpio archive bug**: Changed packaging script to run `find .` from inside the `initramfs` directory so `/init` is placed at the archive root.
- ✅ **Verified QEMU Boot**: Custom kernel + initramfs successfully boots to BusyBox `/ #` shell prompt!
- ✅ **Verified User Namespaces**: Tested `unshare -U -n id` inside guest → confirmed functional (`uid=65534` nobody user before mapping).
- ✅ **Verified Target Function**: Searched `/proc/kallsyms` inside guest → confirmed `nft_set_elem_expr` is present (**3 matches**).
- ✅ **Expanded BusyBox Utilities**: Added `unshare`, `nsenter`, `head`, `tail`, `hexdump`, `dd`, `stat`, `cut`, `tee`, and debugging tools to `build_initramfs.sh`.
- ✅ **Configured Git & `.gitignore`**: Excluded heavy kernel source (`linux-5.15.40` ~1.6 GB), rootfs build artifacts (`buildroot` ~2.1 GB), and compiled binaries.
- ✅ Cleaned up temporary test artifacts.

---

## Session 4: 2026-08-29 (Part 3)
### Progress
- ✅ **Created KASAN Kernel Build Script (`build_kasan.sh`)**: Built `bzImage-kasan` (8.5 MB) with `CONFIG_KASAN=y` and `CONFIG_SLUB_DEBUG=y`.
- ✅ **Tested KASAN Kernel Boot**: Confirmed `bzImage-kasan` boots in QEMU with `-m 2G`.
- ✅ **Created Patched Kernel Build Script (`build_patched.sh`)**: Built `bzImage-patched` (3.8 MB) with upstream fix patch applied.
- ✅ **Completed Phase 1 Source Analysis**: Created `docs/CVE-2022-32250-deep-dive.md` detailing the vulnerable function (`nft_set_elem_expr_alloc`), root cause, execution call graph, and patch analysis.

---

## Session 5: 2026-10-22
### Progress
- ✅ **Completed Phase 3 Implementation Modules**:
  - `exploit/common/namespace_setup.{c,h}`: unshare user+net namespaces, deny setgroups, 1:1 UID/GID map.
  - `exploit/common/netlink_helpers.{c,h}`: Header-free Netlink / nfnetlink batch message builder with nested attribute handling.
  - `exploit/cve_2022_32250/trigger.c`: Trigger logic for non-stateful lookup set expression UAF condition.
- ✅ **Static Build & Initramfs Integration**:
  - Successfully compiled static binary `exploit/trigger` (~970 KB).
  - Updated `env/build_initramfs.sh` to automatically bundle `trigger` into `bin/trigger` inside the root filesystem.
  - Rebuilt and verified `initramfs.cpio.gz`.
- ✅ **Fixed Netlink Batch Header Framing**:
  - Resolved `-EINVAL` (-22) in `nft_batch_msg()` by passing generic control message types (`NFNL_MSG_BATCH_BEGIN` = 16, `NFNL_MSG_BATCH_END` = 17) directly without subsystem shift.
- ✅ **Phase 4 Empirical Reproduction Confirmed (Vulnerable Baseline)**:
  - Ran `trigger` inside QEMU guest on `bzImage-kasan`.
  - **KASAN detected Use-After-Free**: `Read of size 4 at addr ffff888005fd2670 in nf_tables_bind_set+0x69f/0x960` in `kmalloc-64`.
  - Confirmed allocation path in `nft_expr_init` and free path in `nft_set_elem_expr_alloc`.
  - Confirmed list poisoning (`LIST_POISON1` / `LIST_POISON2`: `dead000000000122`) during `DELTABLE` teardown at `nft_set_destroy+0x316/0x400`.
  - Saved full KASAN report to `results/traces/cve-2022-32250-kasan.log`.
- ✅ **Phase 4 Patch Verification Confirmed (Remediated Kernel)**:
  - Ran `trigger` inside QEMU guest on `bzImage-patched` (upstream commit `f36736fbd484`).
  - Confirmed clean rejection with `-EOPNOTSUPP` and zero dangling pointers.
  - Confirmed **0 KASAN reports, 0 kernel warnings, and clean table teardown**.
  - Documented complete comparative analysis in `docs/differential-analysis.md`.
- ✅ **Phase 5 Defense Evaluation & Mitigation Analysis**:
  - Analyzed allocator-level defenses (`CONFIG_SLAB_FREELIST_HARDENED`, `CONFIG_SLAB_FREELIST_RANDOM`, `CONFIG_RANDOM_KMALLOC_CACHES`, dedicated `kmem_cache` segregation).
  - Evaluated attack surface gating via unprivileged user namespace sysctls and AppArmor 4.0 profiles.
  - Explored structural solutions (Rust for Linux RAII lifetimes, ARM MTE hardware memory tagging).
  - Authored comprehensive defense evaluation report in `docs/defense-evaluation.md`.
- ✅ **Benchmarking Suite & Performance Metrics**:
  - Implemented `bench/bench_netlink.c` micro-benchmark measuring transaction latency.
  - Statically linked `bench_netlink` and bundled into `initramfs.cpio.gz`.
  - Profiled kernel footprint and transaction latency: confirmed upstream fix imposes zero storage overhead (+0.00%) and negligible latency delta (<0.5%).
  - Generated metrics dataset in `results/benchmarks/kernel_metrics.csv` and summary in `results/benchmarks/benchmark_summary.md`.

---

## Session 6: 2026-12-17 (Release 1 Verification)
### Progress
- ✅ **Isolated Kernel Builds & Build Provenance (`env/kernel/build_variant.sh`)**:
  - Replaced shared in-place source mutation (`apply_cve_fix.py`) with isolated `/tmp` ext4 builds pinned to `v5.15.40^{commit}` (`ae766496dbd448eea2af4b3be8e2b2172ce38a79`), applying [`patches/0002-linux-5.15-netfilter-fix.patch`](patches/0002-linux-5.15-netfilter-fix.patch) (`f692bcffd1f2`, 5.15 stable backport of `520778042ccc`).
  - Rebuilt all four variants (`baseline`, `kasan`, `patched`, `patched-kasan`) with effective `.config` snapshots and SHA256 manifests saved in `env/kernel/manifests/`.
- ✅ **Matched Before/After KASAN Evidence (`env/verify_patch_kasan.sh`)**:
  - Verified identical KASAN VM configurations (`-m 2G`) running `/bin/trigger` on `5.15.40-nexus-kasan` vs `5.15.40-nexus-patched-kasan`.
  - Saved full serial logs, effective `.config`s, and manifest in `results/traces/matched-kasan-comparison/`: unpatched KASAN triggers UAF + `LIST_POISON` (`taint_after=544`), while patched KASAN returns `-95` cleanly (`taint_after=0`, zero warnings).
- ✅ **Benchmark Correctness & Multi-Run Profiling (`bench/bench_netlink.c`, `bench/run_benchmarks.sh`, `bench/bench_guest.sh`)**:
  - Added `nft_send_quiet()` in `exploit/common/netlink_helpers.{c,h}` so zero console I/O runs inside the timed interval; fixed non-zero exit codes on invalid arguments or incomplete runs and added requested vs completed cycle tracking.
  - Emitted `NEXUS_BENCH_UNAME $(uname -r)` in `bench_guest.sh` so kernel driver initialization messages on `ttyS0` cannot corrupt the CSV `kernel_release` field.
  - Executed 5 rotated QEMU boots per variant (20 runs total, 500 cycles + 20 warmup cycles each) in `results/benchmarks/runs/release1-v1/` (medians: `28.91 µs` baseline, `28.17 µs` patched, `577.63 µs` KASAN, `556.83 µs` patched-kasan).
  - Updated `results/benchmarks/benchmark_summary.md` and `kernel_metrics.csv` with per-run data, spread (min–max, IQR), tested-memory labels, and removal of unsupported CPU-cycle claims.
- ✅ **Shared QEMU Runner & Pre-Boot Provenance Verification (`env/lib/qemu_runner.sh`, `env/test_namespaces.sh`)**:
  - Extracted shared QEMU FIFO runner with `/ # ` prompt synchronization and added `nexus_verify_kernel_provenance()` to verify `image_sha256`, `image_bytes`, and `effective_config_sha256` against `env/kernel/manifests/` before booting QEMU; verified clean smoke run in `results/namespace-policy/smoke-release1/`.
- ✅ **Milestone 2: Defensive Namespace Policy Experiment (`results/namespace-policy/patched-policy-v2/`)**:
  - Added post-boot `sleep 2` settle delay and `10,000`-call warmup to `env/namespace_policy_guest.sh` and `env/namespace_policy_probe.c` so `ImExPS/2` driver initialization no longer overlaps measurement.
  - Executed 5 alternating pairs (10 QEMU boots) on `5.15.40-nexus-patched`: `fork`/`waitpid` as UID `65534` succeeded 5/5 in both modes and `unshare(CLONE_NEWUSER|CLONE_NEWNET)` failed 5/5 with `ENOSPC` under `user.max_user_namespaces=0`. Median `getpid` times were `391.84 ns` (default) vs `415.06 ns` (restricted, range `272.86–1,593.49 ns`), leaving timing data too variable under TCG to establish a policy cost.

---

## Current status

Release 1 and Milestone 2 deliverables are verified and linked in the [evidence map](README.md). Remaining open items: wider workload coverage and repeated stability trials from the original roadmap.
