# Detailed Verification, Formal, Synthesis & Post-P&R Timing Report

**Project:** Parameterized $N \times N$ Output-Stationary Systolic Array Matrix Multiplier with AXI4-Lite Slave Interface  
**All numbers in this document come directly from executed tool runs on this host. No Vivado timing or physical FPGA board results are fabricated.**

---

## 1. Installed & Verified Toolchain

| Tool | Version | Source | Role |
|---|---|---|---|
| **Icarus Verilog** | `14.0 (devel)` | OSS CAD Suite (`20261230`) | Primary SV behavioral simulation (`-g2012 -Wall`) |
| **Verilator** | `5.055 devel` | OSS CAD Suite (`20261230`) | Lint (`-Wall`), IEEE 1800 SVA check (`-DUSE_SVA`), C++ sim + RTL code coverage |
| **WinLibs GCC / g++** | `16.2.0-14.0.0-r3` | **Installed via `winget`** (`BrechtSanders.WinLibs.POSIX.UCRT`) | Compiles Verilator C++ coverage harness |
| **SymbiYosys (SBY)** | `v0.72` | OSS CAD Suite (`20261230`) | Formal verification (BMC + cover) |
| **Yices / Z3** | `Yices 2.8.0` / `Z3 4.15.5` | OSS CAD Suite (`20261230`) | SMT solver backends for formal proofs |
| **Yosys** | `0.72+157` | OSS CAD Suite (`20261230`) | Xilinx 7-series & Lattice ECP5 synthesis + RTL depth (`ltp -noff`) |
| **nextpnr-ecp5** | OSS CAD Suite | OSS CAD Suite (`20261230`) | Real open-source post-P&R Static Timing Analysis (`LFE5U-45F`, CABGA381, speed 8) |
| **Python / NumPy / Matplotlib** | `3.12.10` / `2.4.6` / `3.11.2` | Pre-installed | Golden reference model, vectors, benchmarking, charts |
| **GTKWave** | OSS CAD Suite | OSS CAD Suite (`20261230`) | Waveform viewer (`reports/simulation/demo_n4.vcd`) |

### Items Still Requiring External Hardware / Manual Install
1. **Xilinx Vivado:** Not available on `winget`; requires a ~40–100+ GB manual AMD download with account login and license agreement. Run `vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 4` locally once installed.
2. **Commercial Simulator (`Questa` / `VCS` / `Xcelium`):** Required only for native IEEE 1800 `covergroup` sampling engines (templates live behind `` `ifdef HAS_COVERGROUP ``).
3. **Physical FPGA Board:** No development board is connected to this host.

---

## 2. Dual-Simulator Functional Verification

### 2.1 Icarus Verilog 14.0 Unit Testbenches
| Testbench | Checks Passed | Failed | Highlights |
|---|---:|---:|---|
| `tb/pe_tb.sv` | `26` | `0` | Reset, clear, signed MAC, valid gating, `en=0` hold, 131,072-cycle `INT32` wraparound |
| `tb/systolic_array_tb.sv` | `440` | `0` | `N=2` & `N=4`, worked example, extremes, identity, 40 random matrices |
| `tb/input_skew_tb.sv` | `195` | `0` | Full cycle-exact schedules (`N=2`: `t=0..3`, `N=4`: `t=0..9`) |
| `tb/controller_tb.sv` | `28` | `0` | `LOAD`/`COMPUTE`/`CAPTURE`/`COMPLETE`, `3N-2`/`3N`, busy ignore, mid-reset |
| `tb/matrix_buffers_tb.sv` | `88` | `0` | Row-major indexing, `WSTRB[0]`, `busy` block, atomic `C` snapshot |
| `tb/axi4lite_tb.sv` | `64` | `0` | `AW`/`W` skew, back-pressure stability, simultaneous R/W, `OKAY`/`SLVERR`/`DECERR` |

### 2.2 Top-Level Regressions (Icarus Verilog 14.0 + Verilator 5.055 C++)
| Simulator / Config | Matrices (Dir + Rand) | Matrix Fails | Extra Checks | Assertion Checks (Fails) | Functional Bins |
|---|---:|---:|---:|---:|---:|
| Icarus `14.0` (`N=4`) | `1,011` (`11 + 1,000`) | `0` | `1,060` | `721,354 (0)` | `21/21 (100.0%)` |
| Icarus `14.0` (`N=2`) | `1,012` (`12 + 1,000`) | `0` | `1,048` | `202,705 (0)` | `21/21 (100.0%)` |
| Verilator `5.055` C++ (`N=4`) | `1,011` (`11 + 1,000`) | `0` | `53,670` | Formal + `--assert` | — |

Exact measured cycles in `top_tb.sv`:
- `N = 2`: `start_cmd → DONE = 6` (`3N`), `CYCLE_COUNT = 4` (`3N - 2`).
- `N = 4`: `start_cmd → DONE = 12` (`3N`), `CYCLE_COUNT = 10` (`3N - 2`).

---

## 3. Verilator 5.055 RTL Code Coverage (`N = 4`)

Command: `scripts/run_verilator_cov.bat` (`--coverage-line --coverage-toggle --assert`, GCC `16.2.0`).  
Annotated source files: `reports/coverage/annotated_n4/`.

| Metric | Covered / Total | Percentage | Notes |
|---|---:|---:|---|
| **Line Coverage** | `116 / 118` | **98.3%** | Only 2 unhit lines: unreachable defensive `default:` arms in `controller_fsm.sv` (lines 86–87, 136–138) |
| **Toggle Coverage** | `6,086 / 6,560` | **92.8%** | Unhit bits are upper zero bits of `cycle_count[31:4]`, `t_ext[31:4]`, and upper `s_axi_araddr` |
| **Annotated Lines (All Points Hit)** | `386 / 402` | **96.0%** | Full per-line annotation generated via `verilator_coverage_bin` |

*(Verilator `branch`/`expr`/`fsm` columns report `0/0` because `--coverage-line --coverage-toggle` were explicitly requested.)*

---

## 4. SymbiYosys v0.72 Formal Verification (`smtbmc yices`)

All 6 formal verification tasks (3 modules × `{BMC, Cover}`) **PASSED with zero counterexamples**:

| Module | Task | Depth | Result | Properties Mathematically Proven / Covered |
|---|---|---:|---|---|
| `rtl/pe.sv` | `pe_bmc` | `12` | **PASS** | Exact signed `8×8→16→32b` MAC for **all 65,536 `(a,b)` pairs** simultaneously; invalid-operand hold; `en=0` hold; exact 1-cycle forwarding; sync reset/clear |
| `rtl/pe.sv` | `pe_cover` | `12` | **PASS** | Reachability of `(-128)×(-128) = +16,384` and `(-128)×127 = -16,256` |
| `rtl/controller_fsm.sv` | `controller_fsm_bmc` | `20` | **PASS** | `!(busy && done)`, legal states `0..4` only, `pe_clr` iff `LOAD`, `COMPUTE` always follows `LOAD`, `DONE` rises only after `CAPTURE` at `cycle_count == 3N-2`, no restart while busy, exact Moore outputs |
| `rtl/controller_fsm.sv` | `controller_fsm_cover` | `20` | **PASS** | Reaches `COMPLETE`, back-to-back `COMPLETE → LOAD`, and `COMPLETE → IDLE` |
| `rtl/axi4lite_slave.sv` | `axi4lite_slave_bmc` | `12` | **PASS** | `B` & `R` stability under back-pressure, no `A`/`B`/`START`/`CLEAR` while `busy`, `!(start_cmd && clear_cmd)`, no duplicate accept while response pending, `C` read while `busy \|\| !done` → `SLVERR`/`0`, misaligned read → `DECERR` |
| `rtl/axi4lite_slave.sv` | `axi4lite_slave_cover` | `12` | **PASS** | All 10 cover traces reached (`OKAY`/`SLVERR`/`DECERR` on `B` and `R`, `AW`-first, `W`-first, simultaneous `AW+W`, concurrent `BVALID && RVALID`) |

---

## 5. Synthesis & Open-Source Post-P&R Timing

### 5.1 Xilinx 7-Series Post-Synthesis Mapping (Yosys `0.72+157`, `synth_xilinx -family xc7`)
*(Cell counts only — Vivado timing/slack not available on this host.)*

| Resource | `N = 2` | `N = 4` | `N = 8` | Scaling |
|---|---:|---:|---:|---|
| `DSP48E1` | `4` | `16` | `64` | Exact `N²` (`1` per PE: mult + sign-ext + 32b acc) |
| `FDRE` (FFs) | `382` | `1,176` | `4,345` | `matrix_buffers` uses `48N²` FFs (`50% → 65% → 71%`) |
| `LUT2–LUT6` | `286` | `773` | `2,571` | Driven by `input_skew` (`34 → 167 → 678`) & buffer muxes |
| `CARRY4` | `28` | `29` | `28` | Constant (AXI & FSM adders) |
| `BRAM` | `0` | `0` | `0` | Register arrays |

- **Per-PE footprint:** `1 × DSP48E1`, `18 × FDRE`, `1 × LUT2`, `1 × LUT3`.
- **RTL combinational depth (`N = 4`, `prep -top top -flatten; ltp -noff`):** **`15` logic levels** (`u_fsm.state → busy → axi4lite_slave read-decode priority chain → u_axi.rresp_r`).

![Xilinx 7-Series Resource Scaling](charts/xc7_resource_scaling.png)

### 5.2 Lattice ECP5 Post-P&R Timing Analysis (`Yosys 0.72` + `nextpnr-ecp5`, `LFE5U-45F`, CABGA381, speed 8, OOC)
> **Important:** These are **real post-place-and-route timing numbers on Lattice ECP5**, NOT Xilinx Vivado timing.

| Config | Target | Achieved `Fmax` | Critical Path | Logic Delay | Routing Delay | Routing % | `MULT18X18D` | `TRELLIS_FF` | `TRELLIS_COMB` | `DP16KD` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **`N = 2`** | 100 MHz | **105.56 MHz** (PASS) | `9.47 ns` | `5.20 ns` | `4.27 ns` | `45.1%` | `4` | `474` | `862` | `0` |
| **`N = 4`** | 100 MHz | **78.24 MHz** (FAIL) | `12.78 ns` | `5.67 ns` | `7.11 ns` | `55.6%` | `16` | `1,606` | `2,014` | `0` |
| **`N = 8`** | 50 MHz | **62.31 MHz** (PASS) | `16.05 ns` | `5.64 ns` | `10.41 ns` | `64.9%` | `64` | `6,195` | `7,462` | `0` |

**Key Engineering Finding:** Logic delay stays nearly flat (`5.20 → 5.67 → 5.64 ns`) as `N` scales 4× from 2 to 8, while **routing delay grows 2.44× (`4.27 → 7.11 → 10.41 ns`, reaching 64.9% of the critical path)**. On ECP5, Yosys kept the 32-bit accumulator in fabric `CCU2C` carry chains outside `MULT18X18D`; pipelining the multiplier-to-accumulator stage or mapping to hardened MAC slices (`DSP48E1` on Xilinx, `ALU54B` on ECP5) plus reducing `input_skew` fanout directly recovers `Fmax`.

![ECP5 Post-P&R Timing](charts/ecp5_post_pnr_timing.png)

---

## 6. Hardware vs. Software Performance & Waveform

![Hardware vs Software Latency](charts/hw_vs_sw_latency.png)

![N=4 Compute & Capture Waveform](charts/waveform_n4_compute.png)
