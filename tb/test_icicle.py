#!/usr/bin/env python3
"""Tests of the simulated Icicle Kit board (tb/tb_icicle.sv) with the real loading script.

    python3 tb/test_icicle.py build/icicle/sim ram|xram|control|reload|lenet|lenet_dma|zybo_lenet|dma
"""
import os
import random
import re
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import icicle_run as host  # noqa: E402

SEED = int(os.environ.get("SEED", "1"))


class Sim:
    def __init__(self, sim, log):
        self.log = log
        # Every flip-flop and memory without a reset starts random, as on the real part.
        self.p = subprocess.Popen([sim, "+verilator+rand+reset+2", f"+verilator+seed+{SEED}",
                                   "+MAX_CYCLES=2000000000"], stdout=open(log, "w"), stderr=subprocess.STDOUT)
        end = time.monotonic() + 20
        while not (m := re.search(r"^PORT (\S+)", self.text(), re.M)):
            if time.monotonic() > end or self.p.poll() is not None:
                raise SystemExit(f"simulation did not start: {self.text()}")
            time.sleep(0.05)
        self.port = m[1]

    def text(self):
        return Path(self.log).read_text()

    def close(self):
        self.p.terminate()
        self.p.wait()


def check(ok, what):
    print(f"  {'ok  ' if ok else 'FAIL'} {what}", flush=True)
    if not ok:
        raise SystemExit(1)


def connect(sim):
    b = host.Board(host.PosixPort(sim.port, 115200), patience=60)
    check(b.hold() > 0 and b.clk_hz % 1_000_000 == 0, f"answers, clock {b.clk_hz} Hz")
    return b


def memory(sim, base, size, name):
    rng = random.Random(SEED)
    b = connect(sim)
    image = rng.randbytes(size)
    b.write(base, image)
    check(b.crc(base, size) == zlib.crc32(image), f"all {size // 1024} KB of {name} memory written and read back")
    at = 4 * rng.randrange(size // 4)
    b.write(base + at, struct.pack("<I", struct.unpack_from("<I", image, at)[0] ^ 1 << rng.randrange(32)))
    check(b.crc(base, size) != zlib.crc32(image), f"one changed bit in {name} memory is noticed")


def control(sim):
    b = connect(sim)
    b.port.write(b"W" + struct.pack("<II", 0, 0))
    check(b._read(1) == b"w", "a write of nothing is answered")
    b.port.write(b"C" + struct.pack("<II", 0, 0))
    check(b._read(5) == b"c" + bytes(4), "a check of nothing is answered")
    b.write(0x0200_0000, bytes(64))
    check(b.crc(0x0200_0000, 64) == zlib.crc32(bytes(64)), "an address without memory reads as zero")
    b.port.write(b"W" + struct.pack("<II", 0, 8) + b"half")
    time.sleep(3)           # LOAD_TIMEOUT is 200,000 cycles here
    check(b.hold() > 0, "recovers from a command that stopped halfway")

    # A program that prints one character for ever, then one that ends as failed.
    def rv(*words):
        return struct.pack(f"<{len(words)}I", *words)
    lui_t0, li_a = 0x110002B7, lambda c: 0x00000313 | c << 20
    wait = (0x0842A383, 0x0013F393, 0xFE038CE3)     # lw t2,0x84(t0); andi t2,t2,1; beqz t2,-8
    put = 0x0862A023                                 # sw t1,0x80(t0)
    b.load(host.RAM, rv(lui_t0, li_a(ord("z")), *wait, put, 0xFF1FF06F), host.RAM_BYTES)
    b.port.write(b"G")
    seen = b._read(200)
    check(seen == b"z" * 200, "a program that never ends prints")
    b.port.write(b"WCG")    # must be ignored while it runs
    check(b._read(50) == b"z" * 50, "other commands are ignored while it runs")
    b.hold()
    check(True, "it is stopped from the computer")
    b.load(host.RAM, rv(lui_t0, li_a(ord("e")), *wait, put, li_a(2), 0x0462A023, 0x0000006F), host.RAM_BYTES)
    check(b.run(limit=60) == (False, "e"), "a program that fails is reported as failed")
    b.hold()
    b.load(host.RAM, rv(lui_t0, li_a(ord("k")), *wait, put, li_a(1), 0x0462A023, 0x0000006F), host.RAM_BYTES)
    check(b.run(limit=60) == (True, "k"), "the next one passes without a power cycle")
    time.sleep(1)
    leds = re.findall(r"LEDS run=(\d) pass=(\d) fail=(\d)", sim.text())
    check(leds[-1] == ("1", "1", "0") and ("1", "0", "1") in leds, "the LEDs show pass and fail")


def reload(sim, rounds=16):
    """Stops LeNet at random moments, most of them inside an engine job, and loads again."""
    rng = random.Random(SEED)
    b = connect(sim)
    code, data = host.program("lenet_dma")
    b.load(host.RAM, code, host.RAM_BYTES)
    b.load(host.XRAM, data, host.XRAM_BYTES)
    spare = host.XRAM + host.XRAM_BYTES - 4096         # the program does not use it
    for _ in range(rounds):
        b.port.write(b"G")
        time.sleep(rng.uniform(0.2, 2.5))
        b.hold()
        image = rng.randbytes(1024)
        b.write(spare, image)
        if b.crc(spare, len(image)) != zlib.crc32(image):
            check(False, "memory holds what is loaded after a job was cut off")
        b.load(host.RAM, code, host.RAM_BYTES)
    held = re.findall(r"HELD engine busy=(\d) state=(\w+)\s+memory busy=(\d)", sim.text())
    states = sorted({s for busy, s, _ in held if busy == "1"})
    n = sum(busy == "1" for busy, _, _ in held)
    check(n >= rounds // 4, f"stopped {rounds} times, {n} inside an engine job, {sum(h[2] == '1' for h in held)} "
                            f"with a memory transfer under way, in states {', '.join(states)}")
    b.load(host.XRAM, data, host.XRAM_BYTES)
    passed, text = b.run(limit=300)
    check(passed and "wrong bytes, both ways 0 0 0 0 0" in text, "then LeNet runs from start to end without a wrong byte")


def script(sim, name):
    """The script exactly as a user runs it, with patience for the slow simulation."""
    out = ROOT / "build" / "icicle" / f"{name}.txt"
    r = subprocess.run([sys.executable, str(ROOT / "scripts" / "icicle_run.py"), name, "--port", sim.port,
                        "--quiet", "--patience", "60", "--save", str(out)], text=True, capture_output=True)
    print(r.stdout + r.stderr)
    check(r.returncode == 0, f"icicle_run.py {name}")


if __name__ == "__main__":
    what = sys.argv[2]
    s = Sim(sys.argv[1], str(ROOT / "build" / "icicle" / f"sim_{what}.log"))
    print(f"== icicle {what}")
    try:
        if what == "ram":
            memory(s, host.RAM, host.RAM_BYTES, "on-chip")
        elif what == "xram":
            memory(s, host.XRAM, host.XRAM_BYTES, "external")
        elif what == "control":
            control(s)
        elif what == "reload":
            reload(s)
        else:
            script(s, what)
        check("TB FAIL" not in s.text(), "every byte from the board was well formed")
    finally:
        s.close()
