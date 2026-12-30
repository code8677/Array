# Verification Plan & Measured Results

## 1. Tooling Checked on Host
| Tool | Version / Status | Used For |
|---|---|---|
| Python + NumPy + Matplotlib | Python `3.12.10`, NumPy `2.4.6`, Matplotlib `3.11.2` | Independent golden model, vector generator, performance benchmark, charts |
| Verilator + WinLibs GCC | Verilator `5.055 devel`, GCC `16.2.0` | `--lint-only -Wall` (`N=2,4,8`), `-DUSE_SVA` check, C++ regression (`N=4`) + RTL line/toggle code coverage |
| SymbiYosys + Yices | SBY `v0.72`, Yices `2.8.0` | Formal verification (BMC + cover proofs) on `pe`, `controller_fsm`, `axi4lite_slave` |
| Icarus Verilog | `14.0 (devel)` (`-g2012 -Wall`) | Full unit + top-level behavioral simulation & runtime assertions/functional coverage |
| Yosys + nextpnr-ecp5 | Yosys `0.72+157` | Xilinx 7-series post-synthesis mapping (`synth_xilinx -family xc7`) & Lattice ECP5 post-P&R timing (`LFE5U-45F`) |
| Vivado | Not installed on host | Scripts provided (`scripts/vivado_synth.tcl`, `constraints/timing.xdc`) |

## 2. Verification Results (Actual Executed Runs)

### Unit Testbenches (Icarus Verilog 14.0, `-g2012 -Wall`)
| Testbench | Checks Passed | Checks Failed | Key Scenarios |
|---|---:|---:|---|
| `tb/pe_tb.sv` | `26` | `0` | Reset, clear, signed MAC, forwarding, invalid gating, `en=0` hold, `-128×-128`, 131,072-cycle `INT32` wraparound |
| `tb/systolic_array_tb.sv` | `440` | `0` | `N=2` & `N=4`, worked example, extremes, identity, 40 random matrices |
| `tb/input_skew_tb.sv` | `195` | `0` | Exact cycle-by-cycle `A`/`B`/valid schedules (`N=2`: `t=0..3`, `N=4`: `t=0..9`), `en=0` gating |
| `tb/controller_tb.sv` | `28` | `0` | `LOAD`/`COMPUTE`/`CAPTURE`/`COMPLETE`, `3N-2`/`3N` cycles, busy ignore, back-to-back, mid-reset, `CLEAR` |
| `tb/matrix_buffers_tb.sv` | `88` | `0` | Row-major indexing, `WSTRB[0]` gating, `busy` write block, atomic `C` snapshot isolation |
| `tb/axi4lite_tb.sv` | `64` | `0` | `AW`/`W` skew, back-pressure stability, simultaneous R/W, `OKAY`/`SLVERR`/`DECERR`, misaligned/unmapped |

### Top-Level Regressions (`tb/top_tb.sv` + Python Golden Vectors)
- Seeds: `N=4` uses base seed `42` (`11` directed + `1000` random = `1011`); `N=2` uses seed `1042` (`12` directed + `1000` random = `1012`).
- Randomized AXI timing per element: `AW` delay `[0,2]`, `W` delay `[0,2]`, `BREADY` back-pressure `[0,2]`, `AR` delay `[0,2]`, `RREADY` back-pressure `[0,2]`, periodic concurrent `STATUS` polling during `COMPUTE`.

| Run | Matrices Passed / Failed | Checks Passed / Failed | Runtime Assertion Checks / Fails | Functional Coverage Bins | Measured Cycles (`start→done` / `compute`) |
|---|---:|---:|---:|---:|---|
| `top_tb (N=4)` | `1011 / 0` | `1060 / 0` | `721,354 / 0` | `21/21 (100.0%)` | `12` / `10` (exact match: `3N` / `3N-2`) |
| `top_tb (N=2)` | `1012 / 0` | `1048 / 0` | `202,705 / 0` | `21/21 (100.0%)` | `6` / `4` (exact match: `3N` / `3N-2`) |

### Functional Coverage Breakdown
| Bin Group | `N = 4` Hits | `N = 2` Hits |
|---|---:|---:|
| Operands (`0` / `+` / `-` / `+127` / `-128` / `-128×-128`) | `634 / 15,764 / 15,954 / 601 / 655 / 209` | `155 / 3,979 / 3,962 / 159 / 145 / 21` |
| `BRESP` (`OKAY` / `SLVERR` / `DECERR`) | `33,407 / 10 / 2` | `9,128 / 9 / 2` |
| `RRESP` (`OKAY` / `SLVERR` / `DECERR`) | `17,864 / 3 / 2` | `5,495 / 3 / 2` |
| `AW`/`W` Arrival (`simul` / `AW first` / `W first`) | `11,807 / 10,790 / 10,822` | `3,718 / 2,701 / 2,720` |
| `R/W Overlap` / `B BP` / `R BP` | `5 / 44,106 / 23,251` | `5 / 11,824 / 6,888` |
| Corner Events (`rst_busy` / `start_busy` / `b2b`) | `1 / 1 / 1,014` | `1 / 1 / 1,015` |

### Verilator 5.055 Lint (`--lint-only -Wall`)
- `N = 2`: **0 errors, 0 warnings** (`LINT_N2_OK`)
- `N = 4`: **0 errors, 0 warnings** (`LINT_N4_OK`)
- `N = 8`: **0 errors, 0 warnings** (`LINT_N8_OK`)

## 3. Verilator Code Coverage, Formal Proofs & Commercial SVA Notes
- **RTL Code Coverage (Verilator `5.055` + GCC `16.2.0`, `N=4`):** `1,011/1,011` matrices and `53,670` protocol checks passed (`0` fails), achieving **`98.3%` line coverage (`116/118`)** (only the 2 unreachable defensive `default:` arms in `controller_fsm.sv` are unhit) and **`92.8%` toggle coverage (`6,086/6,560`)**. Annotated RTL lives in `reports/coverage/annotated_n4/`.
- **Formal Verification (SymbiYosys `v0.72` + Yices `2.8.0`):** `6/6` tasks **PASS** (`pe`, `controller_fsm`, `axi4lite_slave` — BMC + cover).
- **Functional coverage vs. native `covergroup`:** Explicit functional coverage hit **`21/21 (100.0%)`** bins per run in Icarus Verilog `14.0`. Native IEEE 1800 `covergroup` sampling requires a commercial simulator (templates live behind `` `ifdef HAS_COVERGROUP ``).
- **Assertions:** All 10 properties executed live as runtime procedural assertions in Icarus Verilog (`924,059` combined checks, `0` failures) **and** elaborated cleanly as IEEE 1800 concurrent SVA properties under Verilator `5.055 -DUSE_SVA`.
- Full report with post-P&R ECP5 timing and charts: [reports/DETAILED_RESULTS.md](../reports/DETAILED_RESULTS.md).
