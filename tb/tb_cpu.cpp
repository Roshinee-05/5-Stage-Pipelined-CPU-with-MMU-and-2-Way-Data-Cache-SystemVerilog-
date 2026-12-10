// tb_cpu.cpp
//
// Self-checking regression runner. For each test program:
//   1. Reset the DUT.
//   2. Load the program into imem via the backdoor load port.
//   3. Run the DUT until HALT/fault (or a cycle timeout).
//   4. Run the same program through the software reference model.
//   5. Compare final architectural state (A, B, C, SP, flags).
//
// This is the scoreboard pattern described in TESTING.md - the
// reference model IS the scoreboard, rather than hand-computed
// expected values per test.
//
// NOTE on program loading at this address width: imem is now 64K
// words deep. Sweeping all 65536 backdoor-load addresses before
// every single test (as the original 256-word design did) would
// make each test's setup alone cost 65536 cycles - impractically
// slow across dozens of tests. Instead, only a small window
// (PROGRAM_LOAD_WINDOW) starting at address 0 is loaded/cleared per
// test. Every test program starts execution at PC=0 and is short,
// so nothing outside that window is ever reached; imem persisting
// stale instructions far outside the window between tests is
// therefore never observable.

#include "Vcpu_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include "reference_model.hpp"
#include "test_programs.hpp"

#include <iostream>
#include <iomanip>

static const int PROGRAM_LOAD_WINDOW = 64;

static vluint64_t sim_time = 0;

static void tick(Vcpu_top* dut, VerilatedVcdC* tfp) {
    dut->clk = 0; dut->eval(); if (tfp) tfp->dump(sim_time++);
    dut->clk = 1; dut->eval(); if (tfp) tfp->dump(sim_time++);
}

static void reset_dut(Vcpu_top* dut, VerilatedVcdC* tfp) {
    dut->rst_n = 0;
    dut->test_ld_en = 0;
    for (int i = 0; i < 4; i++) tick(dut, tfp);
    dut->rst_n = 1;
}

static void load_program(Vcpu_top* dut, VerilatedVcdC* tfp,
                          const std::vector<uint32_t>& prog) {
    int window = std::max((int)prog.size(), PROGRAM_LOAD_WINDOW);
    for (int addr = 0; addr < window; addr++) {
        uint32_t val = (addr < (int)prog.size()) ? prog[addr] : 0x000000;
        dut->test_ld_en    = 1;
        dut->test_ld_addr  = addr;
        dut->test_ld_instr = val;
        tick(dut, tfp);
    }
    dut->test_ld_en = 0;
}

struct DutResult {
    uint8_t  a, b, c;
    uint16_t sp;
    bool z, cflag, n;
    bool halted;
    bool faulted;
    int cycles;
};

static DutResult run_dut(Vcpu_top* dut, VerilatedVcdC* tfp, int max_cycles = 3000) {
    DutResult r{};
    int cyc = 0;
    while (cyc < max_cycles) {
        tick(dut, tfp);
        cyc++;
        if (dut->cpu_halted || dut->cpu_faulted) break;
    }
    r.a = dut->dbg_a;
    r.b = dut->dbg_b;
    r.c = dut->dbg_c;
    r.sp = dut->dbg_sp;
    r.z = dut->dbg_flags & 0x4;   // flags_t packed {z,c,n} -> bit2=z bit1=c bit0=n
    r.cflag = dut->dbg_flags & 0x2;
    r.n = dut->dbg_flags & 0x1;
    r.halted = dut->cpu_halted;
    r.faulted = dut->cpu_faulted;
    r.cycles = cyc;
    return r;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    bool trace = false;
    for (int i = 1; i < argc; i++)
        if (std::string(argv[i]) == "--trace") trace = true;

    Vcpu_top* dut = new Vcpu_top;
    VerilatedVcdC* tfp = nullptr;
    if (trace) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        dut->trace(tfp, 5);
        tfp->open("waveform.vcd");
    }

    auto tests = build_test_suite();
    int pass = 0, fail = 0;

    std::cout << "Running " << tests.size() << " directed tests...\n\n";

    for (auto& tc : tests) {
        reset_dut(dut, tfp);
        load_program(dut, tfp, tc.program);
        reset_dut(dut, tfp);  // re-assert reset so PC/pipeline start clean post-load

        DutResult dr = run_dut(dut, tfp);

        ReferenceModel ref;
        ref.load_program(tc.program);
        bool ref_ok = ref.run();

        bool match = dr.halted == !ref.faulted && dr.faulted == ref.faulted &&
                     (dr.halted || dr.faulted) && ref_ok &&
                     dr.a == ref.A && dr.b == ref.B && dr.c == ref.C &&
                     dr.sp == ref.SP &&
                     dr.z == ref.flags.z && dr.cflag == ref.flags.c && dr.n == ref.flags.n;

        std::cout << std::left << std::setw(28) << tc.name
                   << (match ? "PASS" : "FAIL") << "\n";

        if (!match) {
            std::cout << "  note: " << tc.note << "\n";
            std::cout << "  DUT : A=" << (int)dr.a << " B=" << (int)dr.b
                       << " C=" << (int)dr.c << " SP=" << dr.sp
                       << " Z=" << dr.z << " C=" << dr.cflag << " N=" << dr.n
                       << " halted=" << dr.halted << " faulted=" << dr.faulted
                       << " (" << dr.cycles << " cycles)\n";
            std::cout << "  REF : A=" << (int)ref.A << " B=" << (int)ref.B
                       << " C=" << (int)ref.C << " SP=" << ref.SP
                       << " Z=" << ref.flags.z << " C=" << ref.flags.c
                       << " N=" << ref.flags.n << " halted=" << ref.halted
                       << " faulted=" << ref.faulted << "\n";
            fail++;
        } else {
            pass++;
        }
    }

    std::cout << "\n" << pass << "/" << (pass + fail) << " tests passed.\n";

    if (tfp) { tfp->close(); }
    delete dut;

    return fail == 0 ? 0 : 1;
}
