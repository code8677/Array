# Architecture Specification

## 1. Overview
This accelerator computes $C = A \times B$ for square $N \times N$ matrices (default `N = 4`, verified for `N = 2` and `N = 4`, linted and Yosys-synthesized for `N = 2, 4, 8`) using an **output-stationary 2D systolic array** controlled over a **32-bit AXI4-Lite slave interface**.

## 2. Top-Level Block Diagram

```mermaid
flowchart LR
    CPU["AXI4-Lite Master"] <-->|"32-bit AXI4-Lite"| AXI["axi4lite_slave.sv"]
    AXI -->|"A/B wr, A/B/C rd"| BUF["matrix_buffers.sv"]
    AXI -->|"start_cmd, clear_cmd"| FSM["controller_fsm.sv"]
    FSM -->|"busy, done, cycle_count"| AXI
    FSM -->|"skew_en, compute_t"| SKEW["input_skew.sv"]
    BUF -->|"a_mat_flat, b_mat_flat"| SKEW
    FSM -->|"pe_clr, pe_en"| SA["systolic_array.sv (N x N PE)"]
    SKEW -->|"skewed A/B + valid"| SA
    SA -->|"c_pe_flat"| BUF
    FSM -->|"capture_en"| BUF
```

## 3. Dataflow & Arrival-Time Derivation
- `PE(i, j)` permanently holds the 32-bit signed accumulator for `C[i][j]`.
- `A` propagates horizontally (left → right) through 1-cycle registered hops.
- `B` propagates vertically (top → bottom) through 1-cycle registered hops.
- `input_skew.sv` injects:
  - `A[i][k]` into row `i` at active cycle `t = i + k` (with `a_valid = 1`), else `0` (`valid = 0`).
  - `B[k][j]` into column `j` at active cycle `t = j + k` (with `b_valid = 1`), else `0` (`valid = 0`).
- Arrival time at `PE(i, j)`:
  - From left: `T_A(i, j, k) = (i + k) + j = i + j + k`.
  - From top: `T_B(i, j, k) = (j + k) + i = i + j + k`.
- First MAC: `PE(0, 0)` at `t = 0`.
- Last MAC: `PE(N-1, N-1)` at `t = 3N - 3`.
- Active compute cycles (`CYCLE_COUNT`): **`3N - 2`** (`4` for `N=2`, `10` for `N=4`, `22` for `N=8`).

## 4. Arithmetic Contract
- Inputs `A`, `B`: signed 8-bit two's complement (`[-128, +127]`).
- Product: signed 16-bit (`[-16256, +16384]`), lossless.
- Extension: explicit sign extension from 16-bit to 32-bit.
- Accumulator: signed 32-bit two's-complement modulo `2³²` wraparound.
- Overflow-free matrix size bound: $|C[i][j]| \le N \times 16{,}384 \le 2^{31} - 1 \implies N \le 131{,}071$.

## 5. Controller FSM
```mermaid
stateDiagram-v2
    [*] --> IDLE : ARESETn = 0
    IDLE --> LOAD : start_cmd
    LOAD --> COMPUTE : 1 cycle (pe_clr=1)
    COMPUTE --> COMPUTE : compute_t < 3N - 3
    COMPUTE --> CAPTURE : compute_t == 3N - 3
    CAPTURE --> COMPLETE : 1 cycle (C snapshot <= pe_c_out)
    COMPLETE --> LOAD : start_cmd (back-to-back)
    COMPLETE --> IDLE : clear_cmd
```
- The dedicated 1-cycle `CAPTURE` state prevents sampling `PE(N-1, N-1).acc` on the same clock edge that updates it via non-blocking assignment.
- Total latency from `start_cmd` edge to `DONE = 1`: **`3N` cycles** (`6` for `N=2`, `12` for `N=4`).

## 6. Module Summary
| Module | Purpose |
|---|---|
| `rtl/pe.sv` | Single signed INT8×INT8→INT32 MAC cell with 1-cycle A/B forwarding registers. |
| `rtl/systolic_array.sv` | Parameterized `N×N` `generate` grid of `pe.sv` instances using packed boundary ports. |
| `rtl/input_skew.sv` | Combinational skewed operand feeder & valid generator indexed by `compute_t`. |
| `rtl/controller_fsm.sv` | 5-state synchronous Moore FSM generating control pulses, `busy`, `done`, `cycle_count`. |
| `rtl/matrix_buffers.sv` | Row-major `A`/`B` INT8 register arrays + atomic `C` INT32 snapshot register array. |
| `rtl/axi4lite_slave.sv` | Independent R/W 32-bit AXI4-Lite slave with registered `READY`/`VALID`, `WSTRB`, and response decode. |
| `rtl/top.sv` | Clean integration wrapper parameterized by `N` (default `4`). |
