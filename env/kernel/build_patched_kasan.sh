#!/bin/bash
# NEXUS Patched + KASAN Kernel Build Script (isolated build wrapper)
# Builds the pinned 5.15 fix with identical KASAN instrumentation for matched comparison.
set -euo pipefail
exec bash "$(cd "$(dirname "$0")" && pwd)/build_variant.sh" patched-kasan
