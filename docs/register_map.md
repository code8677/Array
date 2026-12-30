# AXI4-Lite Register & Memory Map

All registers are 32-bit wide and word-aligned (`addr[1:0] == 2'b00`). Any misaligned or unmapped access returns `DECERR` (`2'b11`).

## 1. Control & Status Registers

| Offset | Name | Access | Bits | Description |
|---|---|---|---|---|
| `0x000` | `CTRL` | W1P (reads `0`) | `[0]`: `START`, `[1]`: `CLEAR`, `[31:2]`: reserved | Gated by `WSTRB[0]`. `START` & `CLEAR` simultaneously → `SLVERR`. Either bit while `BUSY` → `SLVERR`. |
| `0x004` | `STATUS` | RO | `[0]`: `BUSY`, `[1]`: `DONE`, `[31:2]`: `0` | Live Moore FSM status. |
| `0x008` | `CYCLE_COUNT` | RO | `[31:0]`: count | Counts active `COMPUTE` cycles (`3N - 2`), excluding `LOAD`, `CAPTURE`, and AXI transfers. |
| `0x00C` | `CONFIG` | RO | `[31:0]`: `N` | Configured matrix dimension parameter `N`. |

## 2. Parameterized Matrix Memory Regions

Row-major indexing: `addr = BASE + 4 * (row * N + col)`.

- `A_BASE = 0x100`, `A_END = 0x100 + 4*N*N - 4`
- `B_BASE = 0x100 + 4*N*N`, `B_END = B_BASE + 4*N*N - 4`
- `C_BASE = 0x100 + 8*N*N`, `C_END = C_BASE + 4*N*N - 4`

| Matrix | `N = 2` | `N = 4` (Default) | `N = 8` | Element Format | Access |
|---|---|---|---|---|---|
| `A` | `0x100–0x10C` | `0x100–0x13C` | `0x100–0x1FC` | Bits `[7:0]` signed INT8; `[31:8]` ignored on write, `0` on read | R/W when `BUSY==0` (write gated by `WSTRB[0]`) |
| `B` | `0x110–0x11C` | `0x140–0x17C` | `0x200–0x2FC` | Bits `[7:0]` signed INT8; `[31:8]` ignored on write, `0` on read | R/W when `BUSY==0` (write gated by `WSTRB[0]`) |
| `C` | `0x120–0x12C` | `0x180–0x1BC` | `0x300–0x3FC` | Signed INT32 (two's-complement modulo `2³²`) | RO when `BUSY==0 && DONE==1` |

## 3. AXI Response Matrix

| Operation | Response | Code |
|---|---|---|
| Write `A`/`B` while idle (even if `WSTRB[0]==0`) | `OKAY` | `2'b00` |
| Write `CTRL` (`START` or `CLEAR`) while idle | `OKAY` | `2'b00` |
| Write `CTRL` with `WSTRB[0]==0` or `WDATA[1:0]==0` | `OKAY` (no-op) | `2'b00` |
| Read `CTRL`, `STATUS`, `CYCLE_COUNT`, `CONFIG` | `OKAY` | `2'b00` |
| Read `A`/`B` while idle | `OKAY` | `2'b00` |
| Read `C` when `DONE==1 && BUSY==0` | `OKAY` | `2'b00` |
| Write `A`/`B`, `START`, or `CLEAR` while `BUSY==1` | `SLVERR` | `2'b10` |
| Read `A`/`B` while `BUSY==1` | `SLVERR` | `2'b10` |
| Read `C` while `BUSY==1` or `DONE==0` | `SLVERR` | `2'b10` |
| Write `C`, `STATUS`, `CYCLE_COUNT`, or `CONFIG` | `SLVERR` | `2'b10` |
| Write `CTRL` with both `START=1` and `CLEAR=1` | `SLVERR` | `2'b10` |
| Unmapped or misaligned address (`addr[1:0] != 2'b00`) | `DECERR` | `2'b11` |

## 4. AXI4-Lite Handshake Timing
- `AWREADY = !aw_seen && !bvalid_r` and `WREADY = !w_seen && !bvalid_r`: strictly registered, zero combinational loop, accepts `AW` and `W` in any order (simultaneous, `AW`-first, or `W`-first), and blocks duplicates while `BVALID` is pending.
- Ideal single write latency (simultaneous `AW+W`, `BREADY=1`): **3 cycles** (`capture` → `wr_fire` → `B handshake`).
- `ARREADY = !rvalid_r`: strictly registered, operates completely independently of the write channel, holds `RDATA`/`RRESP` stable while `RVALID && !RREADY`.
- Ideal single read latency (`RREADY=1`): **2 cycles** (`AR handshake` → `R handshake`).
