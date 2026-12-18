#!/bin/bash
# NEXUS Patched Kernel Build Script (isolated build wrapper)
# Applies patches/0002-linux-5.15-netfilter-fix.patch on a clean source snapshot.
set -euo pipefail
exec bash "$(cd "$(dirname "$0")" && pwd)/build_variant.sh" patched
