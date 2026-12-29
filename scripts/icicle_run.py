#!/usr/bin/env python3
"""Load a program into the Icicle Kit over its USB serial port, run it, and compare.

    python scripts/icicle_run.py lenet --port COM5         LeNet-5 with chilliTPU and in C on Athena
    python scripts/icicle_run.py lenet_dma --port COM5     LeNet-5 with chilliTPU fed by tpu_dma
    python scripts/icicle_run.py zybo_lenet --port COM5    chilliTPU's Zybo program
    python scripts/icicle_run.py dma --port COM5           test of tpu_dma with random jobs
    python scripts/icicle_run.py                           list the serial ports

The board must hold the icicle_top bitstream. Use the first of the four serial ports
of the USB connector J11. The programs are in board/icicle/programs. On Windows this
needs pyserial (python -m pip install pyserial).
Exit code: 0 passed, 1 failed, 2 no usable board.
"""
import argparse
import re
import struct
import sys
import time
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAMS = ROOT / "board" / "icicle" / "programs"
ZYBO_LOG = ROOT.parent / "chilliTPU" / "results" / "board" / "ours.log"
BEFORE = ROOT / "board" / "icicle" / "results" / "lenet.txt"     # the bitstream without tpu_dma
ZYBO_MHZ = 50.0                 # chilliTPU's clock on the Zybo
RAM, RAM_BYTES = 0x0000_0000, 64 * 1024
XRAM, XRAM_BYTES = 0x8000_0000, 256 * 1024
CHUNK = 4096                    # bytes per write command


class BoardError(Exception):
    pass


def open_port(name, baud):
    """A pyserial port, or on a Mac or Linux without pyserial, a plain terminal device."""
    try:
        import serial
    except ImportError:
        if sys.platform == "win32":
            raise BoardError("pyserial is missing: python -m pip install pyserial")
        return PosixPort(name, baud)
    try:
        return serial.Serial(name, baud, timeout=0.05)
    except serial.SerialException as e:
        raise BoardError(f"cannot open {name}: {e}. Is another terminal using it?")


class PosixPort:
    """The part of pyserial's interface used here."""

    def __init__(self, name, baud):
        import os
        import termios
        import tty
        self.os = os
        self.fd = os.open(name, os.O_RDWR | os.O_NOCTTY)
        tty.setraw(self.fd)
        mode = termios.tcgetattr(self.fd)
        mode[2] |= termios.CLOCAL | termios.CREAD
        mode[4] = mode[5] = getattr(termios, f"B{baud}")
        termios.tcsetattr(self.fd, termios.TCSANOW, mode)

    def read(self, n):
        import select
        return self.os.read(self.fd, n) if select.select([self.fd], [], [], 0.05)[0] else b""

    def write(self, data):
        while data:
            data = data[self.os.write(self.fd, data):]

    def close(self):
        self.os.close(self.fd)


class Board:
    """The other end of rtl/soc_loader.sv."""

    def __init__(self, port, patience=5.0):
        self.port = port
        self.patience = patience        # seconds to wait for an expected answer
        self.clk_hz = None

    def _read(self, n):
        data, end = b"", time.monotonic() + self.patience
        while len(data) < n:
            got = self.port.read(n - len(data))
            if got:
                data += got
                end = time.monotonic() + self.patience
            elif time.monotonic() > end:
                raise BoardError(f"the board stopped answering ({len(data)} of {n} bytes)")
        return data

    def hold(self, tries=6):
        """Stop whatever runs and wait for commands. Returns the clock in Hz."""
        for _ in range(tries):
            self.port.write(b"H")
            data, end = b"", time.monotonic() + self.patience / tries + 0.5
            while time.monotonic() < end:
                data += self.port.read(256)
                at = data.rfind(b"\0AT1")
                if at >= 0 and len(data) >= at + 8:
                    self.clk_hz = struct.unpack("<I", data[at + 4:at + 8])[0]
                    return self.clk_hz
        raise BoardError("no answer from the board. Check the port (the first of the four), "
                         "the cable in J11, and that LED0 blinks")

    def write(self, addr, data):
        assert addr % 4 == 0 and len(data) % 4 == 0
        for i in range(0, len(data), CHUNK):
            part = data[i:i + CHUNK]
            self.port.write(b"W" + struct.pack("<II", addr + i, len(part) // 4) + part)
            if self._read(1) != b"w":
                raise BoardError("wrong answer to a write")

    def crc(self, addr, size):
        """CRC-32 of the board's memory, read back by the board."""
        self.port.write(b"C" + struct.pack("<II", addr, size // 4))
        answer = self._read(5)
        if answer[:1] != b"c":
            raise BoardError("wrong answer to a check")
        return struct.unpack("<I", answer[1:])[0]

    def load(self, addr, data, room):
        data += bytes(-len(data) % 4)
        if len(data) > room:
            raise BoardError(f"{len(data)} bytes do not fit at 0x{addr:08x}")
        self.write(addr, data)
        if self.crc(addr, len(data)) != zlib.crc32(data):
            raise BoardError(f"the memory at 0x{addr:08x} does not hold what was sent")
        return len(data)

    def run(self, show=None, limit=600.0):
        """Start the program. Returns (passed, everything it printed)."""
        self.port.write(b"G")
        data, end = b"", time.monotonic() + limit
        while time.monotonic() < end:
            got = self.port.read(4096)
            data += got
            text = data.split(b"\x04")[0]
            if show and got:
                show(got.split(b"\x04")[0].decode("ascii", "replace"))
            if len(data) >= len(text) + 2:
                return data[len(text) + 1:len(text) + 2] == b"P", text.decode("ascii", "replace")
        raise BoardError(f"the program did not finish in {limit:.0f} s")


def program(name):
    base = PROGRAMS / name
    if not base.with_suffix(".bin").is_file():
        have = ", ".join(sorted(p.stem for p in PROGRAMS.glob("*.bin"))) or "none"
        raise BoardError(f"no program '{name}' in {PROGRAMS} (have: {have})")
    return base.with_suffix(".bin").read_bytes(), base.with_suffix(".xbin").read_bytes()


def compare_lenet(text, mhz):
    """LeNet-5 for one digit: Athena alone against Athena with chilliTPU."""
    total = re.search(r"total with TPU (\d+), in C (\d+)", text)
    arrays = re.findall(r"^\w+ \| \d+ \d+ \((\d+)\)", text, re.M)
    if not total or not arrays:
        return "The program did not print its totals.\n"
    tpu, cpu, array = int(total[1]), int(total[2]), sum(map(int, arrays))
    out = [f"LeNet-5, one digit, everything at {mhz:g} MHz", "",
           f"{'':34}{'cycles':>12}{'time':>13}{'digits/s':>11}"]
    for name, c in (("Athena alone, in C", cpu), ("Athena + chilliTPU", tpu),
                    ("  of which inside the array", array)):
        rate = f"{mhz * 1e6 / c:>11.0f}" if c != array else ""
        out.append(f"{name:34}{c:>12,}{c / mhz / 1000:>10.3f} ms{rate}")
    out += ["", f"chilliTPU makes LeNet-5 {cpu / tpu:.1f} times as fast as Athena alone."]
    return "\n".join(out) + "\n"


def compare_dma(text, mhz):
    """LeNet-5 fed by tpu_dma, against the saved run in which Athena moves every word."""
    one, over = re.search(r"total one at a time (\d+)", text), re.search(r"cycles, per digit (\d+)", text)
    if not one or not over:
        return "The program did not print its totals.\n"
    one, over = int(one[1]), int(over[1])
    saved = BEFORE.read_text() if BEFORE.is_file() else ""
    old = re.search(r"clock (\d+) MHz.*total with TPU (\d+), in C (\d+)", saved, re.S)
    rows = [("Athena + chilliTPU + tpu_dma", one, mhz), ("  the same, digits overlapped", over, mhz)]
    if old:
        rows = [("Athena alone, in C *", int(old[3]), int(old[1])),
                ("Athena + chilliTPU *", int(old[2]), int(old[1]))] + rows
    out = ["LeNet-5, one digit", "", f"{'':34}{'cycles':>12}{'time':>13}{'digits/s':>11}"]
    out += [f"{n:34}{c:>12,}{c / f / 1000:>10.3f} ms{f * 1e6 / c:>11.0f}" for n, c, f in rows]
    if old:
        c, f = int(old[2]), int(old[1])
        out += ["", f"tpu_dma makes LeNet-5 {c / f / (one / mhz):.2f} times as fast, and {c / f / (over / mhz):.2f} times with digits overlapped.",
                f"* measured before, on the bitstream without tpu_dma at {f} MHz (board/icicle/results/lenet.txt)"]
    return "\n".join(out) + "\n"


def compare_zybo(text, mhz, log):
    """chilliTPU's own program: this board against the Zybo."""
    def lines(s):
        return [x.strip() for x in s.replace("\r", "").split("\n") if re.match(r"(RESULT|DUMP|Y|PASS|FAIL) ", x)]
    if not log.is_file():
        return f"No Zybo log at {log}, so nothing to compare with.\n", True
    here, there = lines(text), lines(log.read_text())
    same = here == there
    out = [f"{'cycles inside chilliTPU':30}{f'Zybo, {ZYBO_MHZ:g} MHz':>24}{f'Icicle Kit, {mhz:g} MHz':>28}"]
    pattern = r"RESULT design=(\S+) workload=(\S+) cycles=(\d+)"
    zybo = {m[0:2]: int(m[2]) for m in re.findall(pattern, "\n".join(there))}
    for design, load, c in re.findall(pattern, "\n".join(here)):
        z, c = zybo.get((design, load)), int(c)
        left = f"{z:,} = {z / ZYBO_MHZ:.1f} us" if z else "-"
        out.append(f"{design + ' ' + load:30}{left:>24}{f'{c:,} = {c / mhz:.1f} us':>28}")
    equal = sum(a == b for a, b in zip(here, there))
    out += ["", f"{equal} of {len(there)} result lines equal the Zybo's" + ("." if same else ": NOT THE SAME.")]
    return "\n".join(out) + "\n", same


def list_ports():
    try:
        from serial.tools import list_ports as lp
        for p in lp.comports():
            print(f"{p.device}: {p.description}")
    except ImportError:
        print("Install pyserial to list the ports: python -m pip install pyserial")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("program", nargs="?", help="name of a program in board/icicle/programs")
    ap.add_argument("--port", help="serial port, for example COM5")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--zybo-log", type=Path, default=ZYBO_LOG)
    ap.add_argument("--save", type=Path, help="also write the output and the comparison to this file")
    ap.add_argument("--quiet", action="store_true", help="do not show the program's output")
    ap.add_argument("--patience", type=float, default=5.0, help=argparse.SUPPRESS)
    ap.add_argument("--limit", type=float, default=600.0, help="longest run, in seconds")
    a = ap.parse_args()
    if not a.program or not a.port:
        list_ports()
        return 2
    try:
        code, data = program(a.program)
        board = Board(open_port(a.port, a.baud), a.patience)
        mhz = board.hold() / 1e6
        print(f"Board found, clock {mhz:g} MHz. Loading {len(code) + len(data):,} bytes ...", flush=True)
        t = time.monotonic()
        board.load(RAM, code, RAM_BYTES)
        board.load(XRAM, data, XRAM_BYTES)
        print(f"Loaded and checked in {time.monotonic() - t:.1f} s. Running.\n", flush=True)
        show = None if a.quiet else lambda s: print(s, end="", flush=True)
        passed, text = board.run(show, a.limit)
    except BoardError as e:
        print(f"\nERROR: {e}", file=sys.stderr)
        return 2
    report, same = "", True
    if a.program == "lenet":
        report = compare_lenet(text, mhz)
    elif a.program == "lenet_dma":
        report = compare_dma(text, mhz)
    elif a.program == "zybo_lenet":
        report, same = compare_zybo(text, mhz, a.zybo_log)
    end = f"\n{report}\n{'PASS' if passed and same else 'FAIL'}: {a.program} at {mhz:g} MHz\n"
    print(end)
    if a.save:
        a.save.parent.mkdir(parents=True, exist_ok=True)
        a.save.write_text(f"Icicle Kit, clock {mhz:g} MHz, program {a.program}\n\n{text}{end}")
    return 0 if passed and same else 1


if __name__ == "__main__":
    sys.exit(main())
