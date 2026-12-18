# Differential evidence for CVE-2022-32250

This document records the matched diagnostic comparison between unpatched Linux `v5.15.40` and the Linux 5.15 stable fix ([`patches/0002-linux-5.15-netfilter-fix.patch`](../patches/0002-linux-5.15-netfilter-fix.patch)), both built from isolated `git archive HEAD` snapshots with identical `nexus_kasan.config` sanitizer settings and run under identical QEMU TCG arguments (`-m 2G`).

## 1. Matched KASAN Diagnostic Comparison

| Dimension | Unpatched KASAN (`bzImage-kasan`) | Patched KASAN (`bzImage-patched-kasan`) |
|---|---|---|
| **Kernel release** | `5.15.40-nexus-kasan` | `5.15.40-nexus-patched-kasan` |
| **Source commit** | `ae766496dbd448eea2af4b3be8e2b2172ce38a79` (`v5.15.40`) | `ae766496dbd448eea2af4b3be8e2b2172ce38a79` + `0002-linux-5.15-netfilter-fix.patch` |
| **Build manifest** | [`kernel-kasan.manifest.txt`](../results/traces/matched-kasan-comparison/kernel-kasan.manifest.txt) | [`kernel-patched-kasan.manifest.txt`](../results/traces/matched-kasan-comparison/kernel-patched-kasan.manifest.txt) |
| **Effective `.config`** | [`kernel-kasan.config`](../results/traces/matched-kasan-comparison/kernel-kasan.config) | [`kernel-patched-kasan.config`](../results/traces/matched-kasan-comparison/kernel-patched-kasan.config) |
| **Full guest log** | [`unpatched-kasan.log`](../results/traces/matched-kasan-comparison/unpatched-kasan.log) | [`patched-kasan.log`](../results/traces/matched-kasan-comparison/patched-kasan.log) |
| **Userspace error (`NEWSETELEM +lookup`)** | `-95 (Operation not supported)` (`-EOPNOTSUPP`) | `-95 (Operation not supported)` (`-EOPNOTSUPP`) across all 8 rounds |
| **KASAN finding** | `BUG: KASAN: use-after-free in nf_tables_bind_set+0x69f/0x960` (Read of size 4 in `kmalloc-64`) | **None** |
| **Teardown (`DELTABLE nexus`)** | `WARNING` in `nft_set_destroy+0x316/0x400` (`R12: dead000000000122`, `R13: dead000000000100`) | Clean `OK`, zero warnings |
| **Kernel taint (`taint_before -> taint_after`)** | `0 -> 544` (`TAINT_BAD_PAGE \| TAINT_WARN`) | `0 -> 0` |

Run provenance (QEMU version, command line, initramfs SHA256, trigger SHA256, and verification flags) is stored in [`results/traces/matched-kasan-comparison/manifest.txt`](../results/traces/matched-kasan-comparison/manifest.txt) and reproduced via [`env/verify_patch_kasan.sh`](../env/verify_patch_kasan.sh).

### Why Userspace Behavior Alone Is Insufficient

On Round 1, both kernels return the exact same `-95 (Operation not supported)` Netlink error for `NEWSETELEM +lookup`. On `5.15.40-nexus-kasan`, however, `nft_expr_init()` allocates a 64-byte expression in `kmalloc-64` and invokes `nft_lookup_init()` before `nft_set_elem_expr_alloc()` checks `NFT_EXPR_STATEFUL` and calls `kfree()`. Because `nft_expr_destroy()` does not unlink `priv->binding` from `s_target->bindings`, Round 2 triggers an immediate KASAN 4-byte read UAF in `nf_tables_bind_set+0x69f/0x960` at `ffff888005f6b870`, and `DELTABLE` hits `LIST_POISON` (`dead000000000122` / `dead000000000100`) in `nft_set_destroy+0x316/0x400`.

On `5.15.40-nexus-patched-kasan`, moving the `NFT_EXPR_STATEFUL` check into `nft_expr_init()` prior to `kzalloc()` and `nf_tables_newexpr()` rejects the non-stateful expression before any allocation or set binding occurs. All 8 rounds and `DELTABLE nexus` complete with zero KASAN diagnostics, zero kernel warnings, and `taint_after=0`.

*(Note: The `NEWSET +lookup (set variant)` sub-test in `trigger` logs `attribute type 16 has an invalid length` in both kernels due to attribute nesting in that sub-test, while `NEWSETELEM +lookup` exercises the vulnerable `nft_set_elem_expr_alloc()` path cleanly.)*

---

## 2. Fix Identity {#fix-identity}

- **Mainline commit**: [`520778042ccc`](https://github.com/torvalds/linux/commit/520778042ccca019f3ffa136dd0ca565c486cedd) (`netfilter: nf_tables: disallow non-stateful expression in sets earlier`)
- **Linux 5.15 stable backport**: [`f692bcffd1f2`](https://github.com/gregkh/linux/commit/f692bcffd1f2ce5488d24fbcb8eab5f351abf79d), pinned in [`patches/0002-linux-5.15-netfilter-fix.patch`](../patches/0002-linux-5.15-netfilter-fix.patch) and applied by isolated kernel builds (`env/kernel/build_variant.sh`).
- **Historical attribution notes**:
  - Earlier planning docs used the nonexistent shorthand `520778042de0`.
  - Earlier `patches/0001-fix-cve-2022-32250-upstream.patch` cited [`f36736fbd484`](https://github.com/gregkh/linux/commit/f36736fbd48491a8d85cd22f4740d542c5a1546e) (a different stable series backport), and the pre-Release-1 builder used in-place Python string substitutions (`apply_cve_fix.py`) that omitted `err = -EOPNOTSUPP;` above `NFT_EXPR_GC` and built the patched image without KASAN (`nexus_baseline.config`).
  - Pre-isolation unpatched KASAN splat excerpt is preserved at [`results/traces/cve-2022-32250-kasan.log`](../results/traces/cve-2022-32250-kasan.log) for continuity; the matched KASAN evidence in Section 1 supersedes it.
