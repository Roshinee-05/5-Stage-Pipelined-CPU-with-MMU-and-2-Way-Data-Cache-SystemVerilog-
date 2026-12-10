//=============================================================
// tb_common.svh
//
// Shared tasks for the split testbenches (tb_alu.sv, tb_branches.sv,
// tb_callret.sv, tb_hazards.sv, tb_cache.sv, tb_mmu.sv).
//
// This is a textual `include, not a package - each including file
// must first declare, with these exact names, the signals these
// tasks reference: clk, rst_n, test_ld_en, test_ld_addr,
// test_ld_instr, cpu_halted, cpu_faulted, dbg_a, dbg_b, dbg_c,
// dbg_sp, dbg_flags, plus a `cpu_top dut (.*)` instantiation and a
// `always #5 clk = ~clk;` clock generator. This keeps each test
// file genuinely self-contained and independently runnable (no
// package/interface plumbing) while avoiding ~80 lines of
// duplicated task code per file. See TESTING.md for why this
// pattern was chosen over a package of ref-argument tasks.
//=============================================================

task automatic do_reset();
    rst_n = 0;
    test_ld_en = 0;
    repeat (4) @(posedge clk);
    rst_n = 1;
endtask

// Only a small window at the start of imem is loaded/cleared per
// test, not the full 64K address space - every test program starts
// at PC=0 and is short, so nothing beyond this window is ever
// reached, and sweeping all 65536 addresses before every test would
// make simulation impractically slow. See tb_cpu.cpp's identical
// reasoning.
localparam int PROGRAM_LOAD_WINDOW = 64;

task automatic load_program(input logic [INSTR_WIDTH-1:0] prog[], input int len);
    int window;
    window = (len > PROGRAM_LOAD_WINDOW) ? len : PROGRAM_LOAD_WINDOW;
    for (int a = 0; a < window; a++) begin
        test_ld_en    = 1;
        test_ld_addr  = a[ADDR_WIDTH-1:0];
        test_ld_instr = (a < len) ? prog[a] : '0;
        @(posedge clk);
    end
    test_ld_en = 0;
endtask

task automatic run_to_halt(input int max_cycles, output bit halted_ok);
    halted_ok = 0;
    for (int c = 0; c < max_cycles; c++) begin
        @(posedge clk);
        if (cpu_halted || cpu_faulted) begin
            halted_ok = 1;
            break;
        end
    end
endtask

int pass_count = 0;
int fail_count = 0;

task automatic check_result(
    input string name,
    input logic [INSTR_WIDTH-1:0] prog[],
    input int len,
    input logic [DATA_WIDTH-1:0] exp_a, exp_b, exp_c,
    input logic [ADDR_WIDTH-1:0] exp_sp,
    input logic exp_z, exp_c_flag, exp_n
);
    bit halted_ok;
    bit match;

    do_reset();
    load_program(prog, len);
    do_reset();  // clean restart post-load
    run_to_halt(2000, halted_ok);

    match = halted_ok && !cpu_faulted &&
            (dbg_a == exp_a) && (dbg_b == exp_b) && (dbg_c == exp_c) &&
            (dbg_sp == exp_sp) &&
            (dbg_flags.z == exp_z) && (dbg_flags.c == exp_c_flag) &&
            (dbg_flags.n == exp_n);

    if (match) begin
        pass_count++;
        $display("%-24s PASS", name);
    end else begin
        fail_count++;
        $display("%-24s FAIL", name);
        $display("  DUT: A=%0d B=%0d C=%0d SP=%0d Z=%0b C=%0b N=%0b halted=%0b faulted=%0b",
                  dbg_a, dbg_b, dbg_c, dbg_sp, dbg_flags.z, dbg_flags.c, dbg_flags.n, halted_ok, cpu_faulted);
        $display("  EXP: A=%0d B=%0d C=%0d SP=%0d Z=%0b C=%0b N=%0b",
                  exp_a, exp_b, exp_c, exp_sp, exp_z, exp_c_flag, exp_n);
    end
endtask

task automatic finish_suite(input string suite_name);
    $display("\n[%s] %0d/%0d tests passed.\n", suite_name, pass_count, pass_count + fail_count);
    if (fail_count != 0) $fatal(1, "%s regression FAILED", suite_name);
    $finish;
endtask

//-----------------------------------------------------------
// Waveform dump - generic (no per-file module name needed): with
// no explicit scope argument, $dumpvars(0) dumps everything in the
// scope it's called from - since this is `included textually into
// whichever tb_* module includes it, that's automatically "this
// suite's own top module and everything below it", no per-file
// customization required. Always written to waveform.vcd; the
// Makefile's sv-* targets copy it to a suite-specific name
// afterward so multiple suites' waveforms can coexist - see
// TESTING.md for how to open these in GTKWave and which signals
// are worth adding first.
//-----------------------------------------------------------
initial begin
    $dumpfile("waveform.vcd");
    $dumpvars(0);
end

//-----------------------------------------------------------
// SVA regression-guard assertions - shared here so EVERY split
// testbench runs them, not just one. Each encodes an invariant
// that a real, found-and-fixed bug violated (see TESTING.md sec 3
// and CACHE_MMU.md sec 4) - these exist so that bug can never
// silently come back, regardless of which test file happens to be
// running when it would.
//-----------------------------------------------------------
ASSERT_HALT_OPCODE: assert property (
    @(posedge clk) disable iff (!rst_n)
    cpu_halted |-> dbg_memwb_opcode == OP_HALT
) else $error("cpu_halted asserted but MEM/WB opcode was not HALT");

ASSERT_STALL_BUBBLE_TOGETHER: assert property (
    @(posedge clk) disable iff (!rst_n)
    dbg_stall_pc == (dbg_bubble_id_ex || dbg_mem_stall)
) else $error("stall_pc didn't match (hazard bubble OR cache-miss stall) - hold/bubble wiring may be wrong");

// The original pipeline bug (TESTING.md sec 3): a branch must never
// resolve on a cycle where a hazard stall is active for it.
ASSERT_NO_BRANCH_WHILE_STALLED: assert property (
    @(posedge clk) disable iff (!rst_n)
    dbg_branch_taken_id |-> !dbg_stall_pc
) else $error("branch resolved while a hazard stall was active - stale-data bug regressed");
