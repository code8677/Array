"""Generate publication-quality Matplotlib engineering charts from actual tool outputs."""

from __future__ import annotations

import json
import re
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "reports" / "charts"
OUT_DIR.mkdir(parents=True, exist_ok=True)


def parse_yosys_xc7(log_path: Path) -> dict[str, int]:
    text = log_path.read_text(encoding="utf-8", errors="replace")
    idx = text.rfind("Count including submodules.")
    if idx < 0:
        raise ValueError(f"Could not find stats block in {log_path}")
    block = text[idx:]
    counts = {}
    for line in block.splitlines():
        m = re.match(r"^\s+(\d+)\s+([A-Z0-9_]+)\s*$", line)
        if m:
            counts[m.group(2)] = int(m.group(1))
    luts = sum(counts.get(k, 0) for k in ("LUT1", "LUT2", "LUT3", "LUT4", "LUT5", "LUT6"))
    return {
        "DSP48E1": counts.get("DSP48E1", 0),
        "FDRE": counts.get("FDRE", 0),
        "LUT": luts,
        "CARRY4": counts.get("CARRY4", 0),
    }


def parse_ecp5_json(json_path: Path) -> dict:
    data = json.loads(json_path.read_text(encoding="utf-8"))
    fmax_info = data["fmax"]["s_axi_aclk"]
    crit_paths = data.get("critical_paths", [])
    logic_ns = 0.0
    route_ns = 0.0
    if crit_paths:
        for seg in crit_paths[0].get("path", []):
            if seg.get("type") == "logic":
                logic_ns += seg.get("delay", 0.0)
            elif seg.get("type") == "routing":
                route_ns += seg.get("delay", 0.0)
    util = data.get("utilization", {})
    return {
        "fmax_mhz": round(fmax_info["achieved"], 2),
        "constraint_mhz": round(fmax_info["constraint"], 2),
        "logic_ns": round(logic_ns, 2),
        "route_ns": round(route_ns, 2),
        "total_ns": round(logic_ns + route_ns, 2),
        "mult18x18d": util.get("MULT18X18D", {}).get("used", 0),
        "trellis_ff": util.get("TRELLIS_FF", {}).get("used", 0),
        "trellis_comb": util.get("TRELLIS_COMB", {}).get("used", 0),
    }


def plot_xc7_scaling() -> None:
    ns = [2, 4, 8]
    stats = [parse_yosys_xc7(ROOT / "reports" / "synthesis" / f"yosys_n{n}.log") for n in ns]
    x = np.arange(len(ns))
    fig, axes = plt.subplots(1, 3, figsize=(11.5, 3.8))
    fig.suptitle("Yosys 0.72 Xilinx 7-Series (xc7) Post-Synthesis Resource Scaling", fontweight="bold")

    for ax, key, color, title in zip(
        axes,
        ["DSP48E1", "FDRE", "LUT"],
        ["#2563eb", "#059669", "#d97706"],
        ["DSP48E1 Slices (1 / PE)", "Flip-Flops (FDRE)", "LUTs (LUT2–LUT6)"],
    ):
        vals = [s[key] for s in stats]
        bars = ax.bar(x, vals, color=color, width=0.58)
        ax.set_xticks(x, [f"N={n}" for n in ns])
        ax.set_title(title)
        ax.set_ylabel("Cell Count")
        ax.grid(axis="y", linestyle="--", alpha=0.4)
        for bar, v in zip(bars, vals):
            ax.text(bar.get_x() + bar.get_width() / 2, v * 1.02 + 1, f"{v:,}", ha="center", va="bottom", fontsize=9, fontweight="bold")

    fig.tight_layout()
    fig.savefig(OUT_DIR / "xc7_resource_scaling.png", dpi=160)
    plt.close(fig)


def plot_ecp5_timing() -> None:
    ns = []
    info = []
    for n in (2, 4, 8):
        p = ROOT / "reports" / "timing" / f"nextpnr_ecp5_n{n}.json"
        if p.exists():
            ns.append(n)
            info.append(parse_ecp5_json(p))
    if not info:
        return

    x = np.arange(len(ns))
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(10.5, 4.0))
    fig.suptitle("Open-Source Post-P&R Timing: Lattice ECP5 (LFE5U-45F, Yosys + nextpnr-ecp5)\n[NOT Xilinx Vivado Timing]", fontweight="bold", fontsize=11)

    fmaxs = [d["fmax_mhz"] for d in info]
    bars = ax1.bar(x, fmaxs, color="#7c3aed", width=0.5)
    ax1.axhline(100, color="#dc2626", linestyle="--", linewidth=1.2, label="100 MHz Target")
    ax1.set_xticks(x, [f"N={n}" for n in ns])
    ax1.set_ylabel("Post-P&R Fmax (MHz)")
    ax1.set_title("Achieved Maximum Frequency")
    ax1.grid(axis="y", linestyle="--", alpha=0.4)
    ax1.legend()
    for b, v in zip(bars, fmaxs):
        ax1.text(b.get_x() + b.get_width() / 2, v + 2, f"{v:.1f} MHz", ha="center", fontsize=9, fontweight="bold")

    logic = [d["logic_ns"] for d in info]
    route = [d["route_ns"] for d in info]
    ax2.bar(x, logic, color="#0ea5e9", width=0.5, label="Logic Delay (ns)")
    ax2.bar(x, route, bottom=logic, color="#f97316", width=0.5, label="Routing Delay (ns)")
    ax2.set_xticks(x, [f"N={n}" for n in ns])
    ax2.set_ylabel("Critical Path Delay (ns)")
    ax2.set_title("Critical Path Breakdown (Logic vs. Routing)")
    ax2.grid(axis="y", linestyle="--", alpha=0.4)
    ax2.legend()
    for xi, l, r in zip(x, logic, route):
        ax2.text(xi, l + r + 0.3, f"{l+r:.2f} ns", ha="center", fontsize=9, fontweight="bold")

    fig.tight_layout()
    fig.savefig(OUT_DIR / "ecp5_post_pnr_timing.png", dpi=160)
    plt.close(fig)


def plot_performance() -> None:
    perf = json.loads((ROOT / "reports" / "timing" / "performance_model.json").read_text(encoding="utf-8"))
    rows = perf["results"]
    ns = [r["N"] for r in rows]
    x = np.arange(len(ns))
    w = 0.2

    fig, ax = plt.subplots(figsize=(9.5, 4.3))
    series = [
        ("HW Compute-Only @ 100 MHz*", [r["hw_compute_only_us"] for r in rows], "#2563eb"),
        ("HW Ideal E2E (AXI4-Lite) @ 100 MHz*", [r["hw_e2e_ideal_us"] for r in rows], "#059669"),
        ("Python Triple-Loop (Host)", [r["sw_python_loop_us"] for r in rows], "#d97706"),
        ("NumPy matmul (Host)", [r["sw_numpy_us"] for r in rows], "#dc2626"),
    ]
    for idx, (label, vals, color) in enumerate(series):
        bars = ax.bar(x + (idx - 1.5) * w, vals, width=w, label=label, color=color)
        for b, v in zip(bars, vals):
            ax.text(b.get_x() + b.get_width() / 2, v * 1.12, f"{v:.2f}", ha="center", va="bottom", fontsize=7.5, rotation=90)

    ax.set_yscale("log")
    ax.set_xticks(x, [f"N={n}\n({n**3} MACs)" for n in ns])
    ax.set_ylabel("Latency (µs, log scale)")
    ax.set_title("Hardware vs. Software Latency (*100 MHz is an assumed constraint, NOT Vivado Fmax)")
    ax.grid(axis="y", which="both", linestyle="--", alpha=0.35)
    ax.legend(fontsize=8.5, loc="upper left")
    fig.tight_layout()
    fig.savefig(OUT_DIR / "hw_vs_sw_latency.png", dpi=160)
    plt.close(fig)


def plot_waveform_n4() -> None:
    """Plot key signals from reports/simulation/demo_n4.vcd during compute & capture."""
    vcd_path = ROOT / "reports" / "simulation" / "demo_n4.vcd"
    if not vcd_path.exists():
        return

    # Lightweight VCD parser targeting specific top-level signals inside dut.
    want = {
        "fsm_state_dbg": "FSM State",
        "busy": "busy",
        "done": "done",
        "pe_clr": "pe_clr",
        "pe_en": "pe_en",
        "capture_en": "capture_en",
        "cycle_count": "cycle_count",
        "compute_t": "compute_t",
        "a_valid_edge": "a_valid[3:0]",
        "b_valid_edge": "b_valid[3:0]",
    }
    sym_to_name: dict[str, str] = {}
    scope: list[str] = []
    events: dict[str, list[tuple[int, int]]] = {k: [] for k in want}
    t_now = 0
    in_defs = True

    for raw in vcd_path.read_text(encoding="ascii", errors="replace").splitlines():
        line = raw.strip()
        if not line:
            continue
        if in_defs:
            if line.startswith("$scope"):
                scope.append(line.split()[2])
            elif line.startswith("$upscope"):
                scope.pop()
            elif line.startswith("$var"):
                parts = line.split()
                sym, name = parts[3], parts[4]
                if scope == ["waveform_demo_tb", "dut"] and name in want:
                    sym_to_name[sym] = name
            elif line.startswith("$enddefinitions"):
                in_defs = False
        else:
            if line.startswith("#"):
                t_now = int(line[1:]) // 1000  # ps -> ns
            elif line[0] in "01xXzZ":
                sym = line[1:]
                if sym in sym_to_name:
                    val = 1 if line[0] == "1" else 0
                    events[sym_to_name[sym]].append((t_now, val))
            elif line[0] == "b":
                bits, sym = line[1:].split()
                if sym in sym_to_name:
                    val = int(bits.replace("x", "0").replace("z", "0"), 2)
                    events[sym_to_name[sym]].append((t_now, val))

    # Zoom onto active window: 2 cycles before start_cmd -> 3 cycles after done.
    def val_at(sig: str, t: int) -> int:
        v = 0
        for ts, val in events[sig]:
            if ts <= t:
                v = val
            else:
                break
        return v

    busy_rise = next((ts for ts, v in events["busy"] if v == 1), 0)
    done_rise = next((ts for ts, v in events["done"] if v == 1), busy_rise + 140)
    t0 = max(0, busy_rise - 20)
    t1 = done_rise + 30
    ts_grid = list(range(t0, t1 + 1, 1))

    sigs = ["busy", "pe_clr", "pe_en", "capture_en", "done", "fsm_state_dbg", "compute_t", "cycle_count", "a_valid_edge", "b_valid_edge"]
    state_labels = {0: "IDLE", 1: "LOAD", 2: "COMP", 3: "CAPT", 4: "DONE"}

    fig, axes = plt.subplots(len(sigs), 1, figsize=(12, 7.2), sharex=True)
    fig.suptitle("Simulated N=4 Systolic Compute & Capture Waveform (demo_n4.vcd, 10 ns clock)", fontweight="bold")

    for ax, sig in zip(axes, sigs):
        ys = [val_at(sig, t) for t in ts_grid]
        ax.step(ts_grid, ys, where="post", color="#1d4ed8", linewidth=1.6)
        ax.set_ylabel(want[sig], rotation=0, ha="right", va="center", fontsize=8.5, fontweight="bold")
        ax.set_yticks([])
        ax.grid(axis="x", linestyle=":", alpha=0.5)
        ax.spines["top"].set_visible(False)
        ax.spines["right"].set_visible(False)

        if sig in ("busy", "pe_clr", "pe_en", "capture_en", "done"):
            ax.set_ylim(-0.2, 1.3)
        elif sig == "fsm_state_dbg":
            ax.set_ylim(-0.3, 4.6)
            prev = None
            for t in range(t0, t1, 10):
                v = val_at(sig, t + 5)
                if v != prev:
                    ax.text(t + 5, 2.2, state_labels.get(v, str(v)), fontsize=7.5, ha="center", va="center",
                            bbox=dict(boxstyle="round,pad=0.15", fc="#fef3c7", ec="#d97706", lw=0.7))
                    prev = v
        elif sig in ("compute_t", "cycle_count"):
            ax.set_ylim(-0.5, 11.5)
            for t in range(t0, t1, 10):
                v = val_at(sig, t + 5)
                if val_at("pe_en", t + 5) or (sig == "cycle_count" and v > 0):
                    ax.text(t + 5, v + 0.9 if v < 9 else v - 1.7, str(v), fontsize=6.5, ha="center")
        else:
            ax.set_ylim(-0.5, 16.5)

    axes[-1].set_xlabel("Simulation Time (ns)")
    axes[-1].set_xticks(range(t0, t1 + 1, 10))
    fig.tight_layout()
    fig.savefig(OUT_DIR / "waveform_n4_compute.png", dpi=160)
    plt.close(fig)


if __name__ == "__main__":
    plot_xc7_scaling()
    plot_ecp5_timing()
    plot_performance()
    plot_waveform_n4()
    print(f"Charts saved to {OUT_DIR}")
    for p in sorted(OUT_DIR.glob("*.png")):
        print(f"  {p.name} ({p.stat().st_size:,} bytes)")
