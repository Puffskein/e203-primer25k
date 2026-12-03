"""Decode a UART output from an existing VCD; Python 3, no extra packages."""
import argparse
import bisect
import re
from pathlib import Path


def read_uart(path, signal, bit):
    scope = []
    variables = {}
    scale = []
    in_scale = False
    unit_seconds = None
    code = None
    width = None
    positions = []
    states = []
    now = 0
    with Path(path).open(errors="replace") as stream:
        for raw in stream:
            line = raw.strip()
            if line.startswith("$timescale"):
                in_scale = True
            if in_scale:
                scale.append(line)
                if "$end" in line:
                    match = re.search(r"(\d+)\s*(s|ms|us|ns|ps|fs)\b", " ".join(scale))
                    if not match:
                        raise ValueError("Cannot parse VCD timescale")
                    factors = dict(s=1, ms=1e-3, us=1e-6, ns=1e-9, ps=1e-12, fs=1e-15)
                    unit_seconds = int(match[1]) * factors[match[2]]
                    in_scale = False
                continue
            parts = line.split()
            if line.startswith("$scope"):
                scope.append(parts[2])
            elif line.startswith("$upscope"):
                scope.pop()
            elif line.startswith("$var"):
                name = ".".join(scope + [parts[4]])
                variables[name] = (parts[3], int(parts[2]), parts[5:-1])
            elif line.startswith("$enddefinitions"):
                if signal not in variables:
                    raise ValueError("Signal not found: " + signal + "; candidates: " + ", ".join(variables))
                code, width, declared_range = variables[signal]
                if not 0 <= bit < width:
                    raise ValueError("Bit is outside signal width")
                if declared_range and declared_range != [f"[{width-1}:0]"]:
                    raise ValueError("This decoder requires a descending zero-based vector")
                break
        if code is None or unit_seconds is None:
            raise ValueError("Incomplete VCD header")
        for raw in stream:
            line = raw.strip()
            if not line:
                continue
            if line[0] == "#":
                now = int(line[1:])
                continue
            value = None
            if line[0] in "bB":
                fields = line[1:].split()
                if len(fields) == 2 and fields[1] == code:
                    digits = fields[0].lower()
                    pad = digits[0] if digits[0] in "xz" else "0"
                    value = digits.rjust(width, pad)[-1-bit]
            elif width == 1 and line[0].lower() in "01xz" and line[1:] == code:
                value = line[0].lower()
            if value is not None:
                if positions and positions[-1] == now:
                    states[-1] = value
                elif not states or states[-1] != value:
                    positions.append(now)
                    states.append(value)
    return positions, states, now, unit_seconds


def decode(positions, states, end, period):
    def at(t):
        i = bisect.bisect_right(positions, t) - 1
        return states[i] if i >= 0 else "x"

    frames = []
    incomplete = 0
    busy_until = -1
    for i in range(1, len(positions)):
        start = positions[i]
        if start < busy_until or states[i-1] != "1" or states[i] != "0":
            continue
        if start + 9.5 * period > end:
            incomplete += 1
            break
        if at(start + 0.5 * period) != "0":
            continue
        samples = [at(start + (1.5 + b) * period) for b in range(8)]
        stop = at(start + 9.5 * period)
        if any(b not in "01" for b in samples):
            frames.append((start, None, "UNKNOWN_DATA"))
        else:
            byte = sum(int(v) << b for b, v in enumerate(samples))
            frames.append((start, byte, "OK" if stop == "1" else "BAD_STOP"))
        busy_until = start + 9.5 * period
    return frames, incomplete


def main():
    parser = argparse.ArgumentParser(description="Decode normal-polarity UART 8N1 from VCD")
    parser.add_argument("vcd")
    parser.add_argument("--baud", type=float, default=115200)
    parser.add_argument("--signal", default="sys_tb_top.gpio_out")
    parser.add_argument("--bit", type=int, default=17)
    args = parser.parse_args()
    if args.baud <= 0:
        parser.error("baud must be positive")
    ts, vs, end, unit = read_uart(args.vcd, args.signal, args.bit)
    frames, incomplete = decode(ts, vs, end, 1 / (args.baud * unit))
    print(f"Signal: {args.signal}[{args.bit}], UART: {args.baud:g} baud, 8N1")
    print(f"VCD duration: {end * unit * 1000:.6f} ms; signal states: {''.join(sorted(set(vs)))}")
    good = bytearray()
    for t, byte, status in frames[:200]:
        display = "--" if byte is None else f"{byte:02X} {chr(byte)!r}"
        print(f"{t * unit * 1000:12.6f} ms  {display:14s} {status}")
    for _, byte, status in frames:
        if status == "OK":
            good.append(byte)
    print(f"Frames: {len(frames)}; valid: {len(good)}; errors: {len(frames)-len(good)}; incomplete: {incomplete}")
    print("Valid decoded bytes:", repr(bytes(good)))
    if not frames:
        print("No complete UART frame found. Do not infer Hello World passed.")
    elif any(status != "OK" for _, _, status in frames):
        print("Frame errors detected: check actual baud rate, clock and signal selection.")
    else:
        print("Compare decoded bytes with the firmware's expected output.")


if __name__ == "__main__":
    main()
