# Parameterized Systolic Array Matrix Multiplier with AXI4-Lite Slave Interface

![HDL](https://img.shields.io/badge/HDL-SystemVerilog-blue)
![License](https://img.shields.io/badge/License-MIT-green)
![Line Coverage](https://img.shields.io/badge/Verilator%20Line%20Cov-98.3%25-brightgreen)
![Formal](https://img.shields.io/badge/SymbiYosys%20Formal-6%2F6%20PASS-brightgreen)

A modular, parameterized, synthesizable SystemVerilog **output-stationary 2D systolic array** accelerator computing $C = A \times B$ for signed **INT8** matrices with **INT32** accumulation, controlled over a **32-bit AXI4-Lite slave interface**. Designed and documented as a portfolio-grade Digital VLSI / RTL Design project with an independent Python/NumPy golden reference model, self-checking testbenches, protocol assertions, functional coverage, Yosys 7-series synthesis results, and ready-to-run Vivado scripts.

---

## Status Matrix (Strict Fact Separation)

| Category | Status | Details |
|---|---|---|
| **Implemented** | Yes | All 7 RTL modules (`N` parameterized, default `4`), 7 SV testbenches, Verilator C++ harness, SymbiYosys formal harnesses, Python golden model/vectors/charts, Vivado TCL/XDC, docs |
| **Linted & SVA Elaborated** | Yes | **Verilator 5.055 `--lint-only -Wall`** — **0 warnings, 0 errors** for `N = 2, 4, 8`; IEEE 1800 `-DUSE_SVA` elaborated cleanly |
| **Simulated (Dual-Sim)** | Yes | **Icarus Verilog 14.0**: 6/6 unit TBs + **1,011 (`N=4`)** & **1,012 (`N=2`)** matrices (`924,059` assertion checks, `0` fails, `21/21` functional bins). **Verilator 5.055 C++ (`GCC 16.2.0`)**: **1,011/1,011 (`N=4`)**, `53,670` protocol checks (`0` fails) |
| **RTL Code Coverage** | Yes | **Verilator 5.055 (`N=4`)**: **Line `98.3%` (`116/118`)**, **Toggle `92.8%` (`6,086/6,560`)**, **All-point lines `96.0%` (`386/402`)** |
| **Formal Verification** | Yes | **SymbiYosys v0.72 + Yices 2.8.0**: **6/6 PASS** (`pe`, `controller_fsm`, `axi4lite_slave` — BMC + cover proofs) |
| **Synthesized (Yosys `xc7`)** | Yes | **Yosys 0.72+157 (`synth_xilinx -family xc7`)** for `N = 2, 4, 8` (`1 DSP48E1` + `18 FDRE` per PE) |
| **Post-P&R Timing (`ECP5`)** | Yes | **Yosys + `nextpnr-ecp5` (`LFE5U-45F`, OOC)**: `N=2` **105.56 MHz**, `N=4` **78.24 MHz**, `N=8` **62.31 MHz** *(NOT Xilinx Vivado timing)* |
| **Synthesized (Vivado)** | Not run locally | Vivado is not installed (manual ~40–100+ GB AMD download). Scripts ready in [vivado_synth.tcl](scripts/vivado_synth.tcl) and [timing.xdc](constraints/timing.xdc) |
| **Physically Tested on FPGA** | No | No physical FPGA board connected or programmed |

> Full results, formal proof summaries, uncovered-line analysis, and embedded charts live in [reports/DETAILED_RESULTS.md](reports/DETAILED_RESULTS.md).

---

## 1. Motivation & Overview
Sequential single-MAC matrix multiplication requires $N^3$ multiply-accumulate cycles and repeatedly fetches operands from memory. A 2D systolic array reduces compute time to **$3N - 2$ active cycles** using parallel PEs and local neighbor-to-neighbor data reuse, eliminating long global routing paths.

## 2. Top-Level Architecture

```mermaid
flowchart LR
    CPU["External Processor / AXI Master"] <-->|"32-bit AXI4-Lite"| AXI["axi4lite_slave.sv\n(Independent R/W, Reg Decode,\nWSTRB, OKAY/SLVERR/DECERR)"]
    AXI -->|"A/B wr, A/B/C rd"| BUF["matrix_buffers.sv\n(A/B INT8, C INT32 snapshot)"]
    AXI -->|"start_cmd, clear_cmd"| FSM["controller_fsm.sv\n(IDLE/LOAD/COMPUTE/\nCAPTURE/COMPLETE)"]
    FSM -->|"busy, done, cycle_count"| AXI
    FSM -->|"skew_en, compute_t"| SKEW["input_skew.sv\n(Staggered A/B + valid)"]
    BUF -->|"a_mat_flat, b_mat_flat"| SKEW
    FSM -->|"pe_clr, pe_en"| SA["systolic_array.sv\n(N x N grid of pe.sv)"]
    SKEW -->|"skewed A/B + valid"| SA
    SA -->|"c_pe_flat"| BUF
    FSM -->|"capture_en"| BUF
```

## 3. Systolic Array, Output-Stationary Dataflow & PE
- **Output-stationary:** `PE(i,j)` keeps its 32-bit signed accumulator (`C[i][j]`) stationary inside the PE while 8-bit `A` flows **left → right** and 8-bit `B` flows **top → bottom**.
- **PE (`rtl/pe.sv`):** Signed 8×8 multiply → lossless signed 16-bit product (`[-16256, +16384]`) → explicit sign-extension to 32 bits → modulo-`2³²` accumulation gated by `en && a_valid_in && b_valid_in`. Operand registers (`a_out`, `b_out`, valid flags) forward data by 1 clock cycle per hop.
- **Overflow bound:** Worst-case magnitude after `N` products is $N \times 16{,}384$; signed 32-bit is overflow-free for all $N \le 131{,}071$.

## 4. Input Skew & Cycle-Exact Schedule
Row `i` of `A` is delayed by `i` cycles; column `j` of `B` is delayed by `j` cycles (`rtl/input_skew.sv`). With 1-cycle registered inter-PE hops:

$$T(i, j, k) = i + j + k$$

- First MAC: `PE(0,0)` at cycle `t = 0`.
- Last MAC: `PE(N-1,N-1)` at cycle `t = 3N - 3`.
- Active `COMPUTE` cycles (`CYCLE_COUNT`): **`3N - 2`** (`4` for `N=2`, `10` for `N=4`, `22` for `N=8`).
- Controller FSM latency (`start_cmd` → `DONE=1`): **`3N`** (`6` for `N=2`, `12` for `N=4`, including 1-cycle `LOAD` accumulator clear and 1-cycle `CAPTURE` atomic snapshot).

### Worked 2×2 Example
For $A = \begin{bmatrix} 3 & -4 \\ -128 & 2 \end{bmatrix}$ and $B = \begin{bmatrix} 5 & -1 \\ -128 & 7 \end{bmatrix}$:

$$C = \begin{bmatrix} (3)(5)+(-4)(-128) & (3)(-1)+(-4)(7) \\ (-128)(5)+(2)(-128) & (-128)(-1)+(2)(7) \end{bmatrix} = \begin{bmatrix} 527 & -31 \\ -896 & 142 \end{bmatrix}$$

Verified in both `tb/systolic_array_tb.sv`, `python/golden_model.py`, and `tb/top_tb.sv (N=2)`.

## 5. AXI4-Lite Register & Memory Map
Full specification in [docs/register_map.md](docs/register_map.md).

| Address | Name | Access | Description |
|---|---|---|---|
| `0x000` | `CTRL` | W1P (reads `0`) | `[0]=START`, `[1]=CLEAR` (gated by `WSTRB[0]`) |
| `0x004` | `STATUS` | RO | `[0]=BUSY`, `[1]=DONE` |
| `0x008` | `CYCLE_COUNT` | RO | Active `COMPUTE` cycles (`3N - 2`) |
| `0x00C` | `CONFIG` | RO | Configured dimension `N` |
| `0x100 ..` | Matrix `A` | R/W idle | `N×N` words, low byte INT8 (`0x100–0x13C` for `N=4`) |
| `0x100+4N² ..` | Matrix `B` | R/W idle | `N×N` words, low byte INT8 (`0x140–0x17C` for `N=4`) |
| `0x100+8N² ..` | Matrix `C` | RO (`DONE=1`) | `N×N` words, INT32 (`0x180–0x1BC` for `N=4`) |

## 6. Repository Structure & Module Descriptions
- `rtl/`: `pe.sv`, `systolic_array.sv`, `input_skew.sv`, `controller_fsm.sv`, `matrix_buffers.sv`, `axi4lite_slave.sv`, `top.sv`
- `tb/`: `pe_tb.sv`, `systolic_array_tb.sv`, `input_skew_tb.sv`, `controller_tb.sv`, `matrix_buffers_tb.sv`, `axi4lite_tb.sv`, `top_tb.sv`
- `verification/`: `axi_bfm.sv`, `assertions.sv`, `coverage.sv`, `test_vectors/` (`a_n2/4.hex`, `b_n2/4.hex`, `c_n2/4.hex`, `meta.json`)
- `python/`: `golden_model.py`, `generate_vectors.py`, `performance_analysis.py`
- `constraints/`: `timing.xdc` (assumed 100 MHz / 10 ns constraint)
- `scripts/`: `run_verilator.sh`, `run_iverilog.sh`, `run_tests.sh`, `vivado_synth.tcl`
- `docs/`: `architecture.md`, `register_map.md`, `verification_plan.md`
- `reports/`: `simulation/`, `synthesis/`, `timing/`

## 7. How to Reproduce

### Python Golden Model, Vectors & Benchmark
```bash
python python/golden_model.py
python python/generate_vectors.py --num-random 1000 --seed 42
python python/performance_analysis.py --freq-mhz 100 --iters 5000
```

### Verilator Lint (Linux/macOS or OSS CAD Suite)
```bash
bash scripts/run_verilator.sh
# On Windows OSS CAD Suite (cmd.exe):
# call C:\oss-cad-suite\environment.bat
# set "VERILATOR_ROOT=C:\oss-cad-suite\share\verilator"
# verilator_bin --lint-only -Wall -GN=4 --top-module top rtl/*.sv
```

### Icarus Verilog Simulation (with optional GTKWave VCD)
```bash
bash scripts/run_iverilog.sh
# Optional waveform dump for N=4:
vvp reports/simulation/top_n4.vvp +DUMP_VCD
gtkwave reports/simulation/top_n4.vcd
```

### Vivado Out-of-Context Synthesis (When Installed)
```bash
vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 2
vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 4
vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 8
```

## 8. Actual Measured Verification & Coverage Results

| Testbench / Regression | Result | Details |
|---|---|---|
| `pe_tb.sv` | **PASS=26 FAIL=0** | Includes 131,072-cycle `INT32` two's-complement wraparound check |
| `systolic_array_tb.sv` | **PASS=440 FAIL=0** | `N=2` and `N=4`, directed + 40 random |
| `input_skew_tb.sv` | **PASS=195 FAIL=0** | Full staggered `t=0..3` (`N=2`) and `t=0..9` (`N=4`) checks |
| `controller_tb.sv` | **PASS=28 FAIL=0** | Exact FSM states, `3N-2`/`3N` timing, mid-reset, back-to-back |
| `matrix_buffers_tb.sv` | **PASS=88 FAIL=0** | `WSTRB[0]`, `busy` block, atomic `C` snapshot isolation |
| `axi4lite_tb.sv` | **PASS=64 FAIL=0** | `AW`/`W` skew, back-pressure, simultaneous R/W, `OKAY`/`SLVERR`/`DECERR` |
| `top_tb.sv (N=4)` | **1011/1011 matrices PASS** | 11 directed + 1,000 random, `1060` checks, `721,354` assertion checks (`0` fails), `21/21` (100.0%) functional bins, measured `start→done=12`, `compute=10` |
| `top_tb.sv (N=2)` | **1012/1012 matrices PASS** | 12 directed + 1,000 random, `1048` checks, `202,705` assertion checks (`0` fails), `21/21` (100.0%) functional bins, measured `start→done=6`, `compute=4` |

See [docs/verification_plan.md](docs/verification_plan.md) for the full coverage breakdown and functional-vs-code coverage distinction.

## 9. Actual Measured Synthesis Utilization (Yosys 0.72+157, `synth_xilinx -family xc7`)

> **Important:** Numbers below are **real measured post-synthesis cell counts from open-source Yosys `synth_xilinx -family xc7`**, NOT Vivado reports. Setup/hold slack, critical path delay, and `Fmax` are **not reported** because Vivado is unavailable on this host.

| Resource | `N = 2` (4 PEs) | `N = 4` (16 PEs) | `N = 8` (64 PEs) | Notes |
|---|---:|---:|---:|---|
| `DSP48E1` | **4** | **16** | **64** | Exact `N²`: 1 DSP48E1 per PE absorbs mult + sign-ext + 32b acc! |
| `FDRE` (FFs) | **382** | **1,176** | **4,345** | `matrix_buffers` dominates (`192 / 768 / 3,072` FFs = `48N²`) |
| `LUT2–LUT6` | **286** | **773** | **2,571** | Driven by `input_skew` (`34 / 167 / 678` LUTs+MUXF7) & buffer muxes |
| `CARRY4` | **28** | **29** | **28** | Constant (`axi4lite_slave` + `controller_fsm` adders) |
| `INV` / `MUXF7` | **8 / 0** | **10 / 1** | **8 / 1** | Control/mux glue |
| `BRAM` | **0** | **0** | **0** | Register-array buffers |
| `BUFG / IBUF / OBUF` | `1 / 107 / 41` | `1 / 107 / 41` | `1 / 107 / 41` | Fixed AXI4-Lite I/O footprint |

**Per-PE cell footprint (identical across all N):** `1 × DSP48E1`, `18 × FDRE` (`8b A + 8b B + 2 valid FFs`), `1 × LUT2`, `1 × LUT3`.

## 10. Performance Analysis (Assumed 100 MHz Clock — NOT Measured Fmax)
Generated by `python/performance_analysis.py` on Python `3.12.10` / NumPy `2.4.6` (Windows host). Ideal AXI4-Lite transfer cycles use `3` cycles/write and `2` cycles/read (`bfm` in `top_tb.sv` adds handshake idle cycles: `load_AB=160`, `read_C=64` for `N=4`).

| `N` | MACs (`N³`) | Active Compute (`3N-2`) | FSM (`3N`) | Ideal E2E Cycles\* | Single-Tile PE Util | Compute Time @ 100 MHz† | Ideal E2E Time @ 100 MHz† | Python Loop (Measured) | NumPy (Measured) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 2 | 8 | 4 | 6 | 43 | 50.00% | 0.04 µs | 0.43 µs | 1.107 µs | 4.746 µs |
| 4 | 64 | 10 | 12 | 145 | 40.00% | 0.10 µs | 1.45 µs | 4.760 µs | 4.870 µs |
| 8 | 512 | 22 | 24 | 541 | 36.36% | 0.22 µs | 5.41 µs | 30.302 µs | 4.977 µs |

\*`Ideal E2E = 2N²×3 (load A/B) + 3 (START) + 3N (FSM) + 2 (min STATUS read) + N²×2 (read C)`.  
†**Assumed** 100 MHz (`10 ns`) clock constraint matching `constraints/timing.xdc` — **not** measured Vivado timing.

**Honest takeaway:** Compute-only scales as $O(N)$, beating pure Python loops cleanly; however, **AXI4-Lite single-word I/O scales as $O(N^2)$ and dominates end-to-end latency** — at `N = 8`, NumPy on the host CPU (4.98 µs) is slightly faster than ideal end-to-end hardware (5.41 µs at an assumed 100 MHz). Moving to **AXI4-Stream / DMA burst transfers** and packing four INT8 elements per 32-bit word immediately removes that bottleneck.

## 11. Limitations & Future Improvements
- **Limitations:** Single-word AXI4-Lite interface (`O(N²)` load/unload overhead), register-based `matrix_buffers` (`48N²` FFs), single-tile non-overlapped scheduling (~33% asymptotic PE utilization), no Vivado post-P&R timing report or physical FPGA testing yet.
- **Future improvements:** Pack 4 × INT8 operands per 32-bit word; add AXI4-Full / AXI-Stream DMA; infer BRAM for large `N`; overlap consecutive tiles (double-buffered `A`/`B` + wave pipelining) to push PE utilization toward ~100%; run Vivado post-route timing & board validation; run native `covergroup` + code coverage + formal BMC in SymbiYosys/Questa.

---

## 12. Resume Bullets (Copy-Paste Ready, Strictly Accurate)

- Designed a parameterized $N \times N$ output-stationary systolic array matrix multiplier (signed INT8×INT8 → INT32, $T(i,j,k)=i+j+k$, `3N-2` compute cycles) with a 32-bit AXI4-Lite slave (independent `AW`/`W`, `WSTRB`, `OKAY`/`SLVERR`/`DECERR`) in synthesizable SystemVerilog; achieved **0 warnings/errors** under Verilator 5.055 `--lint-only -Wall` for `N=2, 4, 8`.
- Built a dual-simulator verification & formal suite (Python/NumPy golden model, AXI4-Lite BFM, assertions, SymbiYosys/Yices 2.8.0 formal proofs); passed **2,023/2,023 matrices** in Icarus Verilog (`924,059` assertion checks, `100%` functional bins), **1,011/1,011** in Verilator C++ (`GCC 16.2.0`), **98.3% line / 92.8% toggle RTL code coverage**, and **6/6 formal BMC+cover proofs** (`pe`, `controller_fsm`, `axi4lite_slave`).
- Synthesized for Xilinx 7-series via **Yosys 0.72 (`synth_xilinx`)**, mapping **1 `DSP48E1` + 18 `FDRE` per PE** (`N=4`: `16` DSP, `1,176` FF, `773` LUT), closed open-source post-P&R timing on Lattice ECP5 via **`nextpnr-ecp5`** (`N=2`: `105.56 MHz`, `N=4`: `78.24 MHz`, `N=8`: `62.31 MHz`, isolating routing growth from `45%` → `65%` of critical path), and authored Vivado OOC TCL/XDC scripts.
