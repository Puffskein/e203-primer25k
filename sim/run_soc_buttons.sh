#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Build the current main.c first: a stale GPIO-blink ram.hex is not this test.
command -v iverilog >/dev/null
command -v vvp >/dev/null
bash "$script_dir/../firmware/hello_world/build_linux.sh"
bash "$script_dir/sim_sys_tb.sh"

# e203_itcm_ram.v resolves ram.hex relative to this working directory.
cd -- "$script_dir"
vvp ./waveout "$@"
