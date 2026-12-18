#!/bin/bash
# NEXUS Baseline Kernel Build Script (isolated build wrapper)
set -euo pipefail
exec bash "$(cd "$(dirname "$0")" && pwd)/build_variant.sh" baseline
