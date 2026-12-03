#!/usr/bin/env bash
set -euo pipefail

# Standalone peripheral test. No firmware or FPGA primitive models are needed.
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
build_dir="$script_dir/build_led4"
mkdir -p "$build_dir"

iverilog -g2012 -s tb_led4_icb -o "$build_dir/tb_led4_icb.vvp" \
  "$script_dir/../rtl/core/led4_icb.sv" \
  "$script_dir/tb_led4_icb.sv"

cd -- "$build_dir"
vvp ./tb_led4_icb.vvp "$@"
