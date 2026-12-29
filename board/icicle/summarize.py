"""Write reports/<run>/summary.txt from Libero's own reports. Usage: summarize.py <run>

Every number is read from a report; only the logic/routing split of a path is added
up here, from the cell and net lines of its data path."""
import re
import subprocess
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
run = sys.argv[1]
rep = here / "reports" / run
build = run.split("_")[0]
top = "icicle_top" if build in ("board", "dma") else f"fit_{build}"
CORNERS = ("slow_lv_ht", "slow_lv_lt", "fast_hv_lt")


def text(name):
    return (rep / f"{top}_{name}").read_text(errors="replace")


def field(name, s):
    return re.search(rf"^\s*{re.escape(name)}\s+(.*\S)", s, re.M).group(1)


def rev(repo):
    r = subprocess.run(["git", "-C", str(here.parents[2] / repo), "rev-parse", "--short", "HEAD"],
                       capture_output=True, text=True, check=True)
    return r.stdout.strip()


def split_delay(block):
    """(logic, routing) from the clock-to-Q of the first register to the last pin."""
    body = block.split("Data arrival time calculation")[1].split("Data required time calculation")[0]
    start = re.search(r"From: (\S+)", block).group(1)
    data = body[body.index(start):]
    add = lambda kind: sum(float(x) for x in re.findall(rf"\+\s+([\d.]+)\s+{kind}:", data))
    return add("cell"), add("net")


def die():
    return re.search(r"^Die: (\S+)", smax, re.M).group(1)


area = text("compile_netlist_resources.rpt")
smax, smin = text("max_timing_multi_corner.txt"), text("min_timing_multi_corner.txt")
srr = (rep / f"{top}.srr").read_text(errors="replace")
setup, hold = (float(field("Worst Slack (ns):", s)) for s in (smax, smin))
period = field("Required Period (ns):", smax)

out = [f"Build:     {run}",
       f"Libero:    {re.search(r'Version (20[\d.]+)', area).group(1)}",
       f"Synplify:  {re.search(r'Synplify Pro.*', srr).group(0)}",
       f"Revisions: Athena {rev('RV32IMACZ')}, chilliTPU {rev('chilliTPU')}, athena-tpu {rev('athena-tpu')}",
       f"Chip:      {die()}, timing data source: {re.search(r'^Data source: (.*)', smax, re.M).group(1).strip()}",
       "", f"Clock target: {period} ns",
       f"Result: {'MET' if setup >= 0 and hold >= 0 else 'NOT MET'}",
       f"Worst setup slack: {setup} ns ({field('Operating Conditions:', smax)})",
       f"Worst hold slack:  {hold} ns ({field('Operating Conditions:', smin)})",
       ""]
one = rep / f"{top}_max_timing_{CORNERS[0]}.txt"
# A report that was switched off is a stub that says so.
if not one.exists() or "This report was not generated" in one.read_text(errors="replace"):
    CORNERS = ()
    out[-1] = "Those are the worst of all three corners; single-corner reports were not made."
else:
    out[-1] = "Slack per corner (setup / hold, ns):"
for c in CORNERS:
    a, b = (re.search(r"Slack \(ns\):\s+(-?[\d.]+)", text(f"{k}_timing_{c}.txt")).group(1) for k in ("max", "min"))
    out.append(f"  {c}: {a} / {b}")

out += ["", f"{'Resource':<10}{'Used':>8}{'Total':>9}{'Percent':>9}"]
for name in ("4LUT", "DFF", "LSRAM", "uSRAM", "Math"):
    m = re.search(rf"^\| {name}\s+\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*([\d.]+)", area, re.M)
    out.append(f"{name:<10}{m[1]:>8}{m[2]:>9}{m[3]:>9}")

out += ["", "Five worst setup paths (ns):"]
reg = smax.split("SET Register to Register")[1].split("\nSET ")[0]
heads = re.split(r"^Path \d+\s*$", reg.split("Expanded Path 1")[0], flags=re.M)[1:]
blocks = re.split(r"^Expanded Path \d+\s*$", reg, flags=re.M)[1:]
for i, (h, b) in enumerate(zip(heads, blocks), 1):
    logic, route = split_delay(b)
    get = lambda k: re.search(rf"{re.escape(k)}\s+(\S+)", h).group(1)
    assert abs(logic + route - float(get("Delay (ns):"))) < 0.05, (logic, route, get("Delay (ns):"))
    out.append(f"  {i}. {get('From:')} -> {get('To:')}\n"
               f"     slack {get('Slack (ns):')}, delay {get('Delay (ns):')} = logic {logic:.3f} + routing {route:.3f}")

warn = re.findall(r"^@W: *([A-Z]+\d+) *:(.*)", srr, re.M)
out += ["", f"Synthesis warnings: {len(warn)}"]
for code in sorted({c for c, _ in warn}, key=lambda c: -sum(w[0] == c for w in warn)):
    msgs = [m for c, m in warn if c == code]
    out.append(f"  {code}: {len(msgs)}, first: {msgs[0].strip()[:230]}")
out += ["", "Searched for in the synthesis warnings, Microchip's cell library left out (count, first few):"]
for name, pat in (("latches", r"latch"), ("black boxes", r"black.?box"), ("undriven nets", r"undriven|no driver|not driven"),
                  ("ignored initial", r"initial block"), ("combinational loops", r"combinational loop"),
                  ("RAMs turned into registers", r"RAM.*(register|flip|logic)")):
    hits = [f"{c} {m.strip()[:160]}" for c, m in warn if re.search(pat, m, re.I)
            and "syn_comps.v" not in m]  # Microchip's own cell library
    out.append(f"  {name}: {len(hits)}")
    out += [f"    {h}" for h in hits[:3]]
loops = text("timing_combinational_loops.txt").strip().splitlines()[-1]
out.append(f"  timing tool on loops: {loops}")
(rep / "summary.txt").write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
print("\n".join(out))
