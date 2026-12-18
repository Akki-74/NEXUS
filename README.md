# NEXUS

**If both kernels return the same error, how can we tell whether cleanup was safe?** NEXUS follows an object lifetime failure (`CVE-2022-32250`) in Linux `5.15.40` from source to matched KASAN diagnostics, evaluates the upstream 5.15 stable fix, profiles table lifecycle overhead, and measures namespace policy restrictions inside QEMU.

## Evidence map

| Question | Evidence | Finding |
|---|---|---|
| How did the object outlive its allocation? | [Matched unpatched KASAN log](results/traces/matched-kasan-comparison/unpatched-kasan.log) and [source analysis](docs/CVE-2022-32250-deep-dive.md) | `NEWSETELEM +lookup` returns `-95` (`-EOPNOTSUPP`), yet `kmalloc-64` memory is allocated, bound, and freed; Round 2 hits `BUG: KASAN: use-after-free` in `nf_tables_bind_set` and teardown hits `LIST_POISON` (`taint_after=544`). |
| What changed under matched KASAN instrumentation? | [Stable 5.15 fix](patches/0002-linux-5.15-netfilter-fix.patch), [differential evidence](docs/differential-analysis.md), and [matched patched KASAN log](results/traces/matched-kasan-comparison/patched-kasan.log) | Moving `NFT_EXPR_STATEFUL` validation before allocation yields the same `-95` error across 8 rounds with zero KASAN errors, zero warnings, clean `DELTABLE`, and `taint_after=0`. |
| What was timed and what is the spread? | [Benchmark summary](results/benchmarks/benchmark_summary.md), [20-run samples](results/benchmarks/runs/release1-v1/samples.csv), and [benchmark](bench/bench_netlink.c) | Quiet 5-boot/variant measurements of `NEWTABLE`/`DELTABLE` latency: non-KASAN `baseline` (median 28.91 µs, IQR 5.71 µs) and `patched` (median 28.17 µs, IQR 7.93 µs) overlap under TCG; KASAN adds ~20.0× overhead (577.63 µs). Recorded `512M`/`2G` values are tested VM allocations; minimum boot memory is unmeasured. |
| How are builds isolated and traced to results? | [Variant builder](env/kernel/build_variant.sh) and [build manifests](env/kernel/manifests/) | Each variant builds from a pinned `v5.15.40^{commit}` (`ae766496`) archive in `/tmp` with pinned patch hashes, effective `.config` snapshots, and `bzImage` SHA256 manifests verified before every boot and copied alongside each run. |
| Does the guest smoke test enforce pass/fail? | [Shared QEMU runner](env/lib/qemu_runner.sh), [namespace smoke test](env/test_namespaces.sh), and [smoke log](results/namespace-policy/smoke-release1/1-default.log) | Verifies image/config SHA256 provenance before launch, waits for `/ # `, enforces a 90s timeout and exit status, rejects panics/missing markers, and copies provenance manifests. |
| What does restricting user namespaces cost? | [Policy experiment](results/namespace-policy/README.md) and [5-pair data](results/namespace-policy/patched-policy-v2/samples.csv) | Setting `user.max_user_namespaces=0` on `bzImage-patched` leaves UID 65534 `fork`/`waitpid` intact (5/5) and blocks `unshare(CLONE_NEWUSER\|CLONE_NEWNET)` with `ENOSPC` (5/5). Median `getpid` time was 391.84 ns (default, range 349.16–416.14 ns) vs. 415.06 ns (restricted, range 272.86–1,593.49 ns)—too variable under TCG to establish a policy cost. |

## Verification

From the repository root on Linux or WSL2 with `gcc`, `patch`, `qemu-system-x86_64`, `cpio`, `gzip`, and `python3`:

```sh
# 1. Build all four isolated kernel variants and manifests
bash env/kernel/build_variant.sh all

# 2. Rebuild guest initramfs (bundles trigger and bench_netlink)
bash env/build_initramfs.sh

# 3. Run matched KASAN vs patched-KASAN verification
bash env/verify_patch_kasan.sh

# 4. Run multi-boot Netlink table create/delete benchmarks
bash bench/run_benchmarks.sh --runs 5 --rounds 500 --warmup 20

# 5. Run guest smoke check (and --experiment --pairs 5 for namespace policy)
bash env/test_namespaces.sh
bash env/test_namespaces.sh --experiment --pairs 5
```

**Status**: Release 1 deliverables (single-CVE matched KASAN evidence, isolated builds with manifests, benchmark correctness and spread, pass/fail guest smoke checks) and Milestone 2 (paired namespace policy hardening experiment on `bzImage-patched`) are verified. Wider workload coverage and repeated stability trials from the original roadmap remain open. See [session history](SESSION_LOG.md) and [defense analysis](docs/defense-evaluation.md).

## License

Original research code and documentation are MIT licensed (`LICENSE` on the `master` branch). The vendored kernel patch retains its upstream GPL-2.0 attribution.
