// C++ Verilator harness for top.sv (N=4) with full AXI4-Lite protocol testing,
// 1,011 Python golden vectors, randomized AW/W skew & back-pressure, and
// real Verilator RTL code coverage (--coverage-line --coverage-toggle).

#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <random>
#include <string>
#include <vector>

#include "Vtop.h"
#include "verilated.h"
#include "verilated_cov.h"

namespace {
constexpr int N = 4;
constexpr int ELEMS = N * N;
constexpr uint32_t ADDR_CTRL = 0x000;
constexpr uint32_t ADDR_STATUS = 0x004;
constexpr uint32_t ADDR_CYCLE_COUNT = 0x008;
constexpr uint32_t ADDR_CONFIG = 0x00C;
constexpr uint32_t A_BASE = 0x100;
constexpr uint32_t B_BASE = A_BASE + 4 * ELEMS;
constexpr uint32_t C_BASE = A_BASE + 8 * ELEMS;
constexpr uint32_t EXP_COMPUTE_CYC = 3 * N - 2;

int g_pass = 0;
int g_fail = 0;
uint64_t g_sim_time = 0;
}  // namespace

double sc_time_stamp() { return static_cast<double>(g_sim_time); }

namespace {

void chk(const std::string& name, bool cond) {
    if (cond) {
        g_pass++;
    } else {
        std::cerr << "FAIL [" << name << "]\n";
        g_fail++;
    }
}

void tick(Vtop& dut) {
    dut.s_axi_aclk = 0;
    dut.eval();
    g_sim_time += 5;
    dut.s_axi_aclk = 1;
    dut.eval();
    g_sim_time += 5;
}

void reset_dut(Vtop& dut, int cycles = 3) {
    dut.s_axi_aresetn = 0;
    dut.s_axi_awaddr = 0;
    dut.s_axi_awvalid = 0;
    dut.s_axi_wdata = 0;
    dut.s_axi_wstrb = 0;
    dut.s_axi_wvalid = 0;
    dut.s_axi_bready = 0;
    dut.s_axi_araddr = 0;
    dut.s_axi_arvalid = 0;
    dut.s_axi_rready = 0;
    for (int i = 0; i < cycles; ++i) tick(dut);
    dut.s_axi_aresetn = 1;
    tick(dut);
}

uint8_t axi_write(Vtop& dut, uint32_t addr, uint32_t data, uint8_t strb,
                  int aw_delay, int w_delay, int b_bp) {
    bool aw_sent = false, aw_done = false;
    bool w_sent = false, w_done = false;
    int cyc = 0;

    while (!(aw_done && w_done)) {
        if (!aw_sent && cyc >= aw_delay) {
            dut.s_axi_awaddr = addr;
            dut.s_axi_awvalid = 1;
            aw_sent = true;
        }
        if (!w_sent && cyc >= w_delay) {
            dut.s_axi_wdata = data;
            dut.s_axi_wstrb = strb;
            dut.s_axi_wvalid = 1;
            w_sent = true;
        }
        dut.s_axi_aclk = 0;
        dut.eval();
        bool aw_hs = dut.s_axi_awvalid && dut.s_axi_awready;
        bool w_hs = dut.s_axi_wvalid && dut.s_axi_wready;
        dut.s_axi_aclk = 1;
        dut.eval();
        if (aw_hs) {
            aw_done = true;
            dut.s_axi_awvalid = 0;
        }
        if (w_hs) {
            w_done = true;
            dut.s_axi_wvalid = 0;
        }
        cyc++;
    }

    dut.s_axi_bready = 0;
    while (!dut.s_axi_bvalid) tick(dut);
    uint8_t saved_bresp = dut.s_axi_bresp;
    for (int i = 0; i < b_bp; ++i) {
        tick(dut);
        chk("bvalid_held", dut.s_axi_bvalid == 1 && dut.s_axi_bresp == saved_bresp);
    }
    dut.s_axi_bready = 1;
    dut.s_axi_aclk = 0;
    dut.eval();
    uint8_t resp = dut.s_axi_bresp;
    dut.s_axi_aclk = 1;
    dut.eval();
    dut.s_axi_bready = 0;
    return resp;
}

std::pair<uint32_t, uint8_t> axi_read(Vtop& dut, uint32_t addr, int ar_delay, int r_bp) {
    for (int i = 0; i < ar_delay; ++i) tick(dut);
    dut.s_axi_araddr = addr;
    dut.s_axi_arvalid = 1;
    dut.s_axi_rready = 0;
    while (true) {
        dut.s_axi_aclk = 0;
        dut.eval();
        bool ar_hs = dut.s_axi_arvalid && dut.s_axi_arready;
        dut.s_axi_aclk = 1;
        dut.eval();
        if (ar_hs) break;
    }
    dut.s_axi_arvalid = 0;

    while (!dut.s_axi_rvalid) tick(dut);
    uint32_t saved_data = dut.s_axi_rdata;
    uint8_t saved_resp = dut.s_axi_rresp;
    for (int i = 0; i < r_bp; ++i) {
        tick(dut);
        chk("rvalid_held", dut.s_axi_rvalid == 1 && dut.s_axi_rdata == saved_data && dut.s_axi_rresp == saved_resp);
    }
    dut.s_axi_rready = 1;
    dut.s_axi_aclk = 0;
    dut.eval();
    uint32_t data = dut.s_axi_rdata;
    uint8_t resp = dut.s_axi_rresp;
    dut.s_axi_aclk = 1;
    dut.eval();
    dut.s_axi_rready = 0;
    return {data, resp};
}

template <typename T>
std::vector<T> load_hex(const std::string& path) {
    std::ifstream ifs(path);
    if (!ifs) {
        std::cerr << "ERROR: cannot open " << path << "\n";
        std::exit(2);
    }
    std::vector<T> out;
    std::string line;
    while (ifs >> line) {
        out.push_back(static_cast<T>(std::stoul(line, nullptr, 16)));
    }
    return out;
}
}  // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vtop dut;
    std::mt19937 rng(20261230);
    std::uniform_int_distribution<int> d02(0, 2);

    auto vec_a = load_hex<uint8_t>("verification/test_vectors/a_n4.hex");
    auto vec_b = load_hex<uint8_t>("verification/test_vectors/b_n4.hex");
    auto vec_c = load_hex<uint32_t>("verification/test_vectors/c_n4.hex");
    int num_cases = static_cast<int>(vec_c.size() / ELEMS);

    reset_dut(dut);

    // 1. Register & protocol corner cases (hits every branch & toggle in RTL).
    auto [cfg, cfg_r] = axi_read(dut, ADDR_CONFIG, 0, 1);
    chk("cfg_n4", cfg_r == 0 && cfg == 4);
    auto [ctrl_rd, ctrl_r] = axi_read(dut, ADDR_CTRL, 0, 0);
    chk("ctrl_rd_zero", ctrl_r == 0 && ctrl_rd == 0);
    auto [c_pre, c_pre_r] = axi_read(dut, C_BASE, 0, 0);
    chk("rd_C_before_done", c_pre_r == 2 && c_pre == 0);

    // Unmapped & misaligned DECERR (read + write).
    chk("wr_unmapped", axi_write(dut, 0x010, 0x1, 0xF, 0, 1, 1) == 3);
    chk("wr_misaligned", axi_write(dut, 0x102, 0x1, 0xF, 1, 0, 1) == 3);
    chk("wr_above_c", axi_write(dut, 0x200, 0x1, 0xF, 0, 0, 0) == 3);
    chk("rd_unmapped", axi_read(dut, 0x010, 0, 1).second == 3);
    chk("rd_misaligned", axi_read(dut, 0x101, 0, 1).second == 3);
    chk("rd_above_c", axi_read(dut, 0x200, 0, 0).second == 3);

    // Read-only writes -> SLVERR.
    chk("wr_status_ro", axi_write(dut, ADDR_STATUS, 1, 0xF, 0, 0, 0) == 2);
    chk("wr_cycle_ro", axi_write(dut, ADDR_CYCLE_COUNT, 1, 0xF, 0, 0, 0) == 2);
    chk("wr_config_ro", axi_write(dut, ADDR_CONFIG, 2, 0xF, 0, 0, 0) == 2);
    chk("wr_C_ro", axi_write(dut, C_BASE, 0x55, 0xF, 0, 0, 0) == 2);

    // CTRL edge cases: START+CLEAR, masked WSTRB[0], zero payload, CLEAR while idle.
    chk("ctrl_both_slverr", axi_write(dut, ADDR_CTRL, 0x3, 0x1, 0, 0, 0) == 2);
    chk("ctrl_masked", axi_write(dut, ADDR_CTRL, 0x1, 0xE, 0, 0, 0) == 0);
    chk("ctrl_zero", axi_write(dut, ADDR_CTRL, 0x0, 0x1, 0, 0, 0) == 0);
    chk("ctrl_clear_idle", axi_write(dut, ADDR_CTRL, 0x2, 0x1, 0, 0, 0) == 0);

    // Partial WSTRB preservation & full toggle of A/B readback bits (0x00, 0xFF, 0xAA, 0x55).
    chk("wr_A0_ff", axi_write(dut, A_BASE, 0xFFFFFFFFu, 0xF, 0, 0, 0) == 0);
    chk("wr_A0_mask", axi_write(dut, A_BASE, 0x00000000u, 0xE, 0, 0, 0) == 0);
    chk("wr_A0_zero_strb", axi_write(dut, A_BASE, 0x00000033u, 0x0, 0, 0, 0) == 0);
    auto [a0, a0_r] = axi_read(dut, A_BASE, 0, 0);
    chk("rd_A0_kept_ff", a0_r == 0 && a0 == 0xFFu);
    chk("wr_B0_aa", axi_write(dut, B_BASE, 0xAAAAAA55u, 0xF, 0, 0, 0) == 0);
    auto [b0, b0_r] = axi_read(dut, B_BASE, 0, 0);
    chk("rd_B0_55", b0_r == 0 && b0 == 0x55u);

    // Busy guards (START, CLEAR, wr A, wr B, rd A, rd B, rd C while busy).
    chk("start_busy_test", axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0) == 0);
    chk("busy_start_slverr", axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0) == 2);
    chk("busy_clear_slverr", axi_write(dut, ADDR_CTRL, 2, 1, 0, 0, 0) == 2);
    // Wait for DONE before launching next busy-window checks.
    while (!(axi_read(dut, ADDR_STATUS, 0, 0).first & 2u)) {}
    chk("start_busy_win2", axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0) == 0);
    chk("busy_wr_A_slverr", axi_write(dut, A_BASE, 0x12, 1, 0, 0, 0) == 2);
    chk("busy_wr_B_slverr", axi_write(dut, B_BASE, 0x34, 1, 0, 0, 0) == 2);
    while (!(axi_read(dut, ADDR_STATUS, 0, 0).first & 2u)) {}
    chk("start_busy_win3", axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0) == 0);
    chk("busy_rd_A_slverr", axi_read(dut, A_BASE, 0, 0).second == 2);
    chk("busy_rd_B_slverr", axi_read(dut, B_BASE, 0, 0).second == 2);
    chk("busy_rd_C_slverr", axi_read(dut, C_BASE, 0, 0).second == 2);
    while (!(axi_read(dut, ADDR_STATUS, 0, 0).first & 2u)) {}
    // CLEAR from COMPLETE -> IDLE.
    chk("clear_from_done", axi_write(dut, ADDR_CTRL, 2, 1, 0, 0, 0) == 0);
    chk("status_idle_after_clear", axi_read(dut, ADDR_STATUS, 0, 0).first == 0);

    // Mid-compute reset abort.
    chk("start_mid_reset", axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0) == 0);
    tick(dut);
    reset_dut(dut, 2);
    chk("status_after_mid_rst", axi_read(dut, ADDR_STATUS, 0, 0).first == 0);

    // Simultaneous AW+W and AR active overlap while idle.
    dut.s_axi_awaddr = A_BASE + 4;
    dut.s_axi_awvalid = 1;
    dut.s_axi_wdata = 0x77;
    dut.s_axi_wstrb = 1;
    dut.s_axi_wvalid = 1;
    dut.s_axi_bready = 1;
    dut.s_axi_araddr = ADDR_CONFIG;
    dut.s_axi_arvalid = 1;
    dut.s_axi_rready = 1;
    tick(dut);
    dut.s_axi_awvalid = 0;
    dut.s_axi_wvalid = 0;
    dut.s_axi_arvalid = 0;
    while (!(dut.s_axi_bvalid || dut.s_axi_rvalid)) tick(dut);
    while (dut.s_axi_bvalid || dut.s_axi_rvalid) tick(dut);
    dut.s_axi_bready = 0;
    dut.s_axi_rready = 0;

    // 2. Run ALL 1,011 Python golden matrix test vectors (directed + 1,000 random)!
    int mat_pass = 0, mat_fail = 0;
    for (int tc = 0; tc < num_cases; ++tc) {
        int base = tc * ELEMS;
        for (int i = 0; i < ELEMS; ++i) {
            uint8_t rsp = axi_write(dut, A_BASE + 4 * i,
                                    0x55000000u | vec_a[base + i],
                                    0x1, d02(rng), d02(rng), d02(rng));
            if (rsp != 0) mat_fail++;
        }
        for (int i = 0; i < ELEMS; ++i) {
            uint8_t rsp = axi_write(dut, B_BASE + 4 * i,
                                    0xAA000000u | vec_b[base + i],
                                    0x1, d02(rng), d02(rng), d02(rng));
            if (rsp != 0) mat_fail++;
        }
        uint8_t srsp = axi_write(dut, ADDR_CTRL, 1, 1, 0, 0, 0);
        if (srsp != 0) mat_fail++;
        while (!(axi_read(dut, ADDR_STATUS, 0, d02(rng)).first & 2u)) {}

        auto [cc, ccr] = axi_read(dut, ADDR_CYCLE_COUNT, 0, 0);
        if (ccr != 0 || cc != EXP_COMPUTE_CYC) mat_fail++;

        bool ok = true;
        for (int i = 0; i < ELEMS; ++i) {
            auto [got, rr] = axi_read(dut, C_BASE + 4 * i, d02(rng), d02(rng));
            if (rr != 0 || got != vec_c[base + i]) {
                std::cerr << "FAIL [tc=" << tc << " idx=" << i << "] got=0x"
                          << std::hex << got << " exp=0x" << vec_c[base + i] << std::dec << "\n";
                ok = false;
            }
        }
        if (ok) mat_pass++;
        else mat_fail++;
    }

    // Write coverage data file.
    Verilated::threadContextp()->coveragep()->write("reports/coverage/verilator_cov_n4.dat");

    std::cout << "============================================================\n";
    std::cout << "Verilator C++ (N=4): MATRIX_PASS=" << mat_pass << " MATRIX_FAIL=" << mat_fail << "\n";
    std::cout << "Verilator C++ (N=4): PROTO_PASS=" << g_pass << " PROTO_FAIL=" << g_fail << "\n";
    std::cout << "============================================================\n";
    return (mat_fail == 0 && g_fail == 0) ? 0 : 1;
}
