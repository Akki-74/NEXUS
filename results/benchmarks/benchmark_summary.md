# Netfilter Table Create/Delete Latency Benchmark

**Run ID**: `release1-v1` ([`runs/release1-v1/manifest.txt`](runs/release1-v1/manifest.txt))  
**Workload**: [`bench/bench_netlink.c`](../../bench/bench_netlink.c) — synchronous Netlink batch `NEWTABLE` + `DELTABLE` pairs inside an unprivileged user+net namespace (`ns_setup_user_net()`), 500 timed cycles (1,000 batch operations) per boot after 20 warmup cycles and a 2-second post-boot settle delay.  
**Runner**: [`bench/run_benchmarks.sh`](../../bench/run_benchmarks.sh) (`-accel tcg -smp 1`, rotated variant order across 5 independent rounds = 20 guest boots).  
**Important Scope Note**: This benchmark measures **Netfilter table create/delete latency**, not `nft_expr_init()` expression parsing throughput. Console I/O is suppressed inside the timed interval (`nft_send_quiet()`), and incomplete runs fail with a non-zero exit status.

---

## 1. Summary Across Variants (5 Independent Boots Each)

| Kernel Variant | Tested `-m` Setting | `bzImage` Size | Median Op Latency | Min–Max Range | IQR | Median Cycle (`new+del`) | Median Throughput |
|:---|:---:|---:|---:|---:|---:|---:|---:|
| `baseline` (`5.15.40-nexus-baseline`) | `512M` | 3,973,872 B (3.79 MiB) | **14.20 µs** | 13.66–19.22 µs | 3.92 µs | 28.39 µs | 70,438.21 ops/s |
| `patched` (`5.15.40-nexus-patched`) | `512M` | 3,973,840 B (3.79 MiB) | **14.20 µs** | 13.01–17.01 µs | 2.47 µs | 28.40 µs | 70,411.53 ops/s |
| `kasan` (`5.15.40-nexus-kasan`) | `2G` | 8,849,168 B (8.44 MiB) | **364.10 µs** | 346.14–384.61 µs | 30.22 µs | 728.20 µs | 2,746.50 ops/s |
| `patched-kasan` (`5.15.40-nexus-patched-kasan`) | `2G` | 8,848,592 B (8.44 MiB) | **344.75 µs** | 341.10–372.93 µs | 20.33 µs | 689.51 µs | 2,900.62 ops/s |

Summary CSVs: [`kernel_metrics.csv`](kernel_metrics.csv) · [`runs/release1-v1/summary.csv`](runs/release1-v1/summary.csv)

---

## 2. Individual Run Measurements

Full per-run samples and guest serial logs are stored in [`runs/release1-v1/samples.csv`](runs/release1-v1/samples.csv) and [`runs/release1-v1/`](runs/release1-v1/):

| Run | Variant | Cycles (Done/Req) | Elapsed (s) | Mean Cycle (µs) | Mean Op (µs) | Throughput (ops/s) |
|---:|:---|---:|---:|---:|---:|---:|
| 1 | `baseline` | 500/500 | 0.013864 | 27.73 | 13.86 | 72,131.78 |
| 2 | `baseline` | 500/500 | 0.016149 | 32.30 | 16.15 | 61,923.03 |
| 3 | `baseline` | 500/500 | 0.014197 | 28.39 | 14.20 | 70,438.21 |
| 4 | `baseline` | 500/500 | 0.019222 | 38.44 | 19.22 | 52,025.07 |
| 5 | `baseline` | 500/500 | 0.013659 | 27.32 | 13.66 | 73,209.37 |
| 1 | `patched` | 500/500 | 0.013683 | 27.37 | 13.68 | 73,084.72 |
| 2 | `patched` | 500/500 | 0.017012 | 34.02 | 17.01 | 58,781.83 |
| 3 | `patched` | 500/500 | 0.013014 | 26.03 | 13.01 | 76,841.68 |
| 4 | `patched` | 500/500 | 0.014202 | 28.40 | 14.20 | 70,411.53 |
| 5 | `patched` | 500/500 | 0.014613 | 29.23 | 14.61 | 68,430.72 |
| 1 | `kasan` | 500/500 | 0.384608 | 769.22 | 384.61 | 2,600.05 |
| 2 | `kasan` | 500/500 | 0.346139 | 692.28 | 346.14 | 2,889.02 |
| 3 | `kasan` | 500/500 | 0.374719 | 749.44 | 374.72 | 2,668.67 |
| 4 | `kasan` | 500/500 | 0.352746 | 705.49 | 352.75 | 2,834.90 |
| 5 | `kasan` | 500/500 | 0.364100 | 728.20 | 364.10 | 2,746.50 |
| 1 | `patched-kasan` | 500/500 | 0.341103 | 682.21 | 341.10 | 2,931.67 |
| 2 | `patched-kasan` | 500/500 | 0.344754 | 689.51 | 344.75 | 2,900.62 |
| 3 | `patched-kasan` | 500/500 | 0.344549 | 689.10 | 344.55 | 2,902.34 |
| 4 | `patched-kasan` | 500/500 | 0.372930 | 745.86 | 372.93 | 2,681.47 |
| 5 | `patched-kasan` | 500/500 | 0.353384 | 706.77 | 353.38 | 2,829.79 |

---

## 3. Interpretation & Caveats

1. **Table Create/Delete Overlap Between `baseline` and `patched`**:  
   Under single-vCPU QEMU TCG emulation, `baseline` (median `14.20 µs`, range `13.66–19.22 µs`) and `patched` (median `14.20 µs`, range `13.01–17.01 µs`) have identical medians and overlapping distributions. `kasan` (`346.14–384.61 µs`) and `patched-kasan` (`341.10–372.93 µs`) also overlap across runs. Because this benchmark exercises table lifecycle paths rather than `nft_expr_init()`, it verifies absence of regression on table operations under TCG rather than measuring the instruction-level cost of the `NFT_EXPR_STATEFUL` check.
2. **KASAN Instrumentation Tax**:  
   Removing serial console printing from the timed loop exposes the true runtime cost of `CONFIG_KASAN=y` + `CONFIG_SLUB_DEBUG=y` on Netlink table operations under TCG: **~25.6× slower** median per-operation latency (`364.10 µs` vs. `14.20 µs`), whereas an earlier broken measurement that printed 1,000 `ttyS0` lines inside the timed loop obscured that difference (`124.6 µs` vs. `48.2 µs`).
3. **Tested VM Memory Allocations**:  
   The `512M` and `2G` values are the tested QEMU `-m` settings recorded in [`runs/release1-v1/manifest.txt`](runs/release1-v1/manifest.txt). Minimum required boot memory for either configuration was not empirically determined.
4. **Provenance**:  
   Effective kernel `.config` files and build manifests for all four variants are archived inside [`runs/release1-v1/`](runs/release1-v1/) alongside the build SHA256 hashes.
