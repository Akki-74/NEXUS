# Netfilter Table Create/Delete Latency Benchmark

**Run ID**: `release1-v1` ([`runs/release1-v1/manifest.txt`](runs/release1-v1/manifest.txt))  
**Workload**: [`bench/bench_netlink.c`](../../bench/bench_netlink.c) — synchronous Netlink batch `NEWTABLE` + `DELTABLE` pairs inside an unprivileged user+net namespace (`ns_setup_user_net()`), 500 timed cycles (1,000 batch operations) per boot after 20 warmup cycles and a 2-second post-boot settle delay.  
**Runner**: [`bench/run_benchmarks.sh`](../../bench/run_benchmarks.sh) (`-accel tcg -smp 1`, rotated variant order across 5 independent rounds = 20 guest boots).  
**Important Scope Note**: This benchmark measures **Netfilter table create/delete latency**, not `nft_expr_init()` expression parsing throughput. Console I/O is suppressed inside the timed interval (`nft_send_quiet()`), and incomplete runs fail with a non-zero exit status.

---

## 1. Summary Across Variants (5 Independent Boots Each)

| Kernel Variant | Tested `-m` Setting | `bzImage` Size | Median Op Latency | Min–Max Range | IQR | Median Cycle (`new+del`) | Median Throughput |
|:---|:---:|---:|---:|---:|---:|---:|---:|
| `baseline` (`5.15.40-nexus-baseline`) | `512M` | 3,973,872 B (3.79 MiB) | **28.91 µs** | 23.25–33.28 µs | 5.71 µs | 57.83 µs | 34,584.57 ops/s |
| `patched` (`5.15.40-nexus-patched`) | `512M` | 3,973,840 B (3.79 MiB) | **28.17 µs** | 21.58–32.44 µs | 7.93 µs | 56.35 µs | 35,492.88 ops/s |
| `kasan` (`5.15.40-nexus-kasan`) | `2G` | 8,849,168 B (8.44 MiB) | **577.63 µs** | 538.24–781.87 µs | 175.69 µs | 1,155.25 µs | 1,731.22 ops/s |
| `patched-kasan` (`5.15.40-nexus-patched-kasan`) | `2G` | 8,848,592 B (8.44 MiB) | **556.83 µs** | 491.33–607.77 µs | 64.24 µs | 1,113.66 µs | 1,795.88 ops/s |

Summary CSVs: [`kernel_metrics.csv`](kernel_metrics.csv) · [`runs/release1-v1/summary.csv`](runs/release1-v1/summary.csv)

---

## 2. Individual Run Measurements

Full per-run samples and guest serial logs are stored in [`runs/release1-v1/samples.csv`](runs/release1-v1/samples.csv) and [`runs/release1-v1/`](runs/release1-v1/):

| Run | Variant | Cycles (Done/Req) | Elapsed (s) | Mean Cycle (µs) | Mean Op (µs) | Throughput (ops/s) |
|---:|:---|---:|---:|---:|---:|---:|
| 1 | `baseline` | 500/500 | 0.023248 | 46.50 | 23.25 | 43,014.08 |
| 2 | `baseline` | 500/500 | 0.029983 | 59.97 | 29.98 | 33,351.91 |
| 3 | `baseline` | 500/500 | 0.028591 | 57.18 | 28.59 | 34,975.84 |
| 4 | `baseline` | 500/500 | 0.028915 | 57.83 | 28.91 | 34,584.57 |
| 5 | `baseline` | 500/500 | 0.033279 | 66.56 | 33.28 | 30,049.17 |
| 1 | `patched` | 500/500 | 0.021580 | 43.16 | 21.58 | 46,339.89 |
| 2 | `patched` | 500/500 | 0.030866 | 61.73 | 30.87 | 32,397.76 |
| 3 | `patched` | 500/500 | 0.028175 | 56.35 | 28.17 | 35,492.88 |
| 4 | `patched` | 500/500 | 0.025869 | 51.74 | 25.87 | 38,656.66 |
| 5 | `patched` | 500/500 | 0.032443 | 64.89 | 32.44 | 30,822.96 |
| 1 | `kasan` | 500/500 | 0.781869 | 1,563.74 | 781.87 | 1,278.99 |
| 2 | `kasan` | 500/500 | 0.548518 | 1,097.04 | 548.52 | 1,823.09 |
| 3 | `kasan` | 500/500 | 0.656264 | 1,312.53 | 656.26 | 1,523.78 |
| 4 | `kasan` | 500/500 | 0.538235 | 1,076.47 | 538.24 | 1,857.92 |
| 5 | `kasan` | 500/500 | 0.591680 | 1,155.25 | 577.63 | 1,731.22 |
| 1 | `patched-kasan` | 500/500 | 0.562622 | 1,125.24 | 562.62 | 1,777.39 |
| 2 | `patched-kasan` | 500/500 | 0.550571 | 1,101.14 | 550.57 | 1,816.30 |
| 3 | `patched-kasan` | 500/500 | 0.556829 | 1,113.66 | 556.83 | 1,795.88 |
| 4 | `patched-kasan` | 500/500 | 0.607766 | 1,215.53 | 607.77 | 1,645.37 |
| 5 | `patched-kasan` | 500/500 | 0.491328 | 982.66 | 491.33 | 2,035.30 |

---

## 3. Interpretation & Caveats

1. **Table Create/Delete Overlap Between `baseline` and `patched`**:  
   Under single-vCPU QEMU TCG emulation, `baseline` (median `28.91 µs`, range `23.25–33.28 µs`) and `patched` (median `28.17 µs`, range `21.58–32.44 µs`) have tightly overlapping distributions. `kasan` (`538.24–781.87 µs`) and `patched-kasan` (`491.33–607.77 µs`) also overlap across runs. Because this benchmark exercises table lifecycle paths rather than `nft_expr_init()`, it verifies absence of regression on table operations under TCG rather than measuring the instruction-level cost of the `NFT_EXPR_STATEFUL` check.
2. **KASAN Instrumentation Tax**:  
   Removing serial console printing from the timed loop exposes the true runtime cost of `CONFIG_KASAN=y` + `CONFIG_SLUB_DEBUG=y` on Netlink table operations under TCG: **~20.0× slower** median per-operation latency (`577.63 µs` vs. `28.91 µs`), whereas an earlier broken measurement that printed 1,000 `ttyS0` lines inside the timed loop obscured that difference (`124.6 µs` vs. `48.2 µs`).
3. **Tested VM Memory Allocations**:  
   The `512M` and `2G` values are the tested QEMU `-m` settings recorded in [`runs/release1-v1/manifest.txt`](runs/release1-v1/manifest.txt). Minimum required boot memory for either configuration was not empirically determined.
4. **Provenance**:  
   Effective kernel `.config` files and build manifests for all four variants are archived inside [`runs/release1-v1/`](runs/release1-v1/) alongside the build SHA256 hashes.
