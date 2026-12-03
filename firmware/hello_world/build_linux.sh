#!/usr/bin/env bash
set -euo pipefail
project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
case "${1:-}" in
    ""|--primer25k) ;;
    *) echo "Usage: bash build_linux.sh [--primer25k]" >&2; exit 2 ;;
esac
if (( $# > 1 )); then echo "Too many arguments" >&2; exit 2; fi
command -v riscv-none-elf-gcc >/dev/null
command -v python3 >/dev/null
cd -- "$project_dir/Debug"
make clean
# Use portable source rather than a prebuilt host-specific makehex64 binary.
make HEXTOOL='python3 ../../../tools/makehex64/makehex64.py'
test -s e203_uart_demo.elf
test -s e203_uart_demo.bin
test -s ram.hex
if [[ "${1:-}" == --primer25k ]]; then
    python3 ../../../tools/prepare_primer25k.py --prepare
fi
printf 'BUILD PASS: firmware/hello_world/Debug/{e203_uart_demo.elf,e203_uart_demo.bin,ram.hex}\n'
