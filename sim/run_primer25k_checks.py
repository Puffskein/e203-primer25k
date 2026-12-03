#!/usr/bin/env python3
"""Fast portable checks; requires iverilog and vvp on PATH, no firmware build.

Checks board project elaboration, constrained port coverage, and clock control.
Does NOT run E203 firmware, vendor PLL simulation, synthesis or timing analysis.
"""
import re
import os
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "gowin_prj/e203_primer25k.gprj"


def run(args, cwd):
    # Native Icarus on Windows can reject absolute paths containing Chinese;
    # relative source paths work even when the project directory has that name.
    command = [os.path.relpath(a, cwd) if isinstance(a, Path) and a.is_relative_to(ROOT)
               else str(a) for a in args]
    result = subprocess.run(command, cwd=cwd, capture_output=True)
    if result.stdout:
        print(result.stdout.decode("utf-8", errors="replace"), end="")
    if result.returncode:
        print(f"FAILED: {command[0]} returned {result.returncode}")
        print(result.stderr.decode("utf-8", errors="replace"))
        raise SystemExit(result.returncode)
    if result.stderr:
        lines = result.stderr.decode("utf-8", errors="replace").splitlines()
        print(f"Compiler emitted {len(lines)} diagnostic lines (existing SoC width warnings).")


def main():
    tree = ET.parse(PROJECT).getroot()
    assert tree.find("Device").get("pn") == "GW5A-LV25MG121NC1/I0"
    sources = []
    for item in tree.find("FileList"):
        path = (PROJECT.parent / item.get("path")).resolve()
        assert path.is_file(), f"Missing source: {path}"
        if item.get("type") == "file.verilog":
            sources.append(path)
    assert ROOT / "rtl/core/e203_clk_unit.v" not in sources
    assert sum("module clk_unit" in p.read_text(encoding="utf-8", errors="replace")
               for p in sources) == 1
    cst = (PROJECT.parent / "primer25k.cst").read_text()
    ports = dict(re.findall(r'IO_LOC\s+"([^"]+)"\s+(\w+);', cst))
    expected = {"clk50", "reset_btn", "key_inc_n", "key_dec_n", "uart_rx", "uart_tx"}
    expected |= {f"led_seg[{i}]" for i in range(8)} | {f"led_cc[{i}]" for i in range(4)}
    assert set(ports) == expected and len(set(ports.values())) == len(expected)
    assert ports["led_cc[0]"] == "L11" and ports["led_cc[3]"] == "L5"
    assert set(re.findall(r'IO_PORT\s+"([^"]+)"', cst)) == expected
    print(f"PASS: project source selection and all {len(expected)} physical pins")

    with tempfile.TemporaryDirectory(prefix="primer25k_") as tmp:
        model = ROOT / "sim/primer25k/plla_test_model.v"
        clock = ROOT / "rtl/boards/primer25k/clk_unit.v"
        exe = Path(tmp) / "clock.vvp"
        run(["iverilog", "-g2012", "-s", "tb_clock", "-o", exe, model, clock,
             ROOT / "sim/primer25k/tb_clock.sv"], ROOT)
        run(["vvp", exe], ROOT)
        # Use the exact source list from the deliverable board project.
        # Only PLLA is replaced by a test fixture; no CPU simulation is run.
        run(["iverilog", "-g2005", "-s", "e203_primer25k_top", "-o",
             Path(tmp) / "board.vvp", "-I", ROOT / "rtl/core", model, *sources],
            PROJECT.parent)
        print("PASS: complete 25K SoC RTL elaborates (Verilog-2005, ideal PLLA fixture)")


if __name__ == "__main__":
    main()
