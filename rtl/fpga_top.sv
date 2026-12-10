//=============================================================
// fpga_top.sv
//
// Board-level wrapper around cpu_top for real hardware bring-up.
// cpu_top itself is unchanged - this file exists because cpu_top's
// port list is a VERIFICATION interface (dozens of dbg_* taps, a
// testbench-only backdoor program-load port), not a board
// interface, and those are two different things that shouldn't be
// conflated on a real chip/bitstream. See FPGA_GUIDE.md.
//
// What this wrapper does:
//   1. Converts an active-HIGH board reset button into the
//      active-LOW rst_n cpu_top expects (Basys3/Nexys/Arty buttons
//      are active-high by default - check your board's XDC).
//   2. Ties off the backdoor test-load port (test_ld_en = 0) - on
//      real hardware there's no testbench driving it, so the
//      program comes entirely from imem's $readmemh-loaded
//      sim/program.hex, baked in at synthesis time.
//   3. Picks a SMALL, deliberate subset of cpu_top's debug outputs
//      to expose to real pins (the accumulator, halted, and
//      faulted status) - leaving the rest unconnected. Unconnected
//      output ports are fine in SystemVerilog (`.port()` with
//      nothing inside) and synthesis will simply not build the
//      logic that only feeds them if nothing else needs it.
//
// IMPORTANT - read before wiring this to a board: this CPU has no
// concept of "wait for the user to look at the LEDs" - it runs a
// short program to completion in a handful of microseconds at a
// typical 100MHz board clock, then HALTS and FREEZES (see
// cpu_top.sv's halt_seen/stopped logic - PC stops updating, so
// every dbg_* output holds its final value indefinitely). That
// freeze-on-halt behavior is exactly why this wrapper doesn't need
// a clock divider for a basic demo: `led` will correctly show the
// program's final answer, continuously, the moment you power on
// the board - you do NOT need to catch it "mid-execution." If you
// want to actually WATCH execution happen instruction-by-instruction
// (a much better demo), see FPGA_GUIDE.md's single-step section.
//=============================================================
module fpga_top
    import cpu_pkg::*;
#(
    parameter string IMEM_INIT_FILE = "sim/program.hex"
)(
    input  logic       clk,        // board clock (e.g. 100 MHz)
    input  logic       btn_rst,    // active-HIGH reset button
    output logic [7:0] led,        // final value of the accumulator (A)
    output logic        led_halted,
    output logic        led_faulted
);

    logic rst_n;
    assign rst_n = ~btn_rst;

    // All of cpu_top's other outputs are genuinely useful for
    // simulation but not wired to any physical pin here - declared
    // so the instantiation below can name every port explicitly
    // (clearer than positional connection for a 40+ port module),
    // left unconnected on purpose.
    /* verilator lint_off UNUSEDSIGNAL */
    /* verilator lint_off PINCONNECTEMPTY */
    logic cpu_halted, cpu_faulted;
    logic [DATA_WIDTH-1:0] dbg_a, dbg_b, dbg_c;
    logic [ADDR_WIDTH-1:0] dbg_pc, dbg_sp;
    flags_t dbg_flags;

    cpu_top #(
        .IMEM_INIT_FILE(IMEM_INIT_FILE)
    ) u_cpu (
        .clk               (clk),
        .rst_n             (rst_n),
        .cpu_halted        (cpu_halted),
        .cpu_faulted       (cpu_faulted),
        .dbg_a             (dbg_a),
        .dbg_b             (dbg_b),
        .dbg_c             (dbg_c),
        .dbg_pc            (dbg_pc),
        .dbg_sp            (dbg_sp),
        .dbg_flags         (dbg_flags),
        .dbg_we_a          (),
        .dbg_wdata_a       (),
        .dbg_idex_valid    (),
        .dbg_idex_opcode   (),
        .dbg_exmem_valid   (),
        .dbg_exmem_opcode  (),
        .dbg_memwb_valid   (),
        .dbg_memwb_opcode  (),
        .dbg_dmem_addr     (),
        .dbg_dmem_wdata    (),
        .dbg_dmem_rdata    (),
        .dbg_dmem_we       (),
        .dbg_is_call_mem   (),
        .dbg_is_ret_mem    (),
        .dbg_branch_taken_id (),
        .dbg_ret_taken_mem (),
        .dbg_stall_pc      (),
        .dbg_bubble_id_ex  (),
        .dbg_flush_if_id   (),
        .dbg_flush_id_ex   (),
        .dbg_id_opcode     (),
        .dbg_vaddr         (),
        .dbg_paddr         (),
        .dbg_mmu_fault     (),
        .dbg_tlb_we        (),
        .dbg_dcache_hit    (),
        .dbg_dcache_busy   (),
        .dbg_mem_stall     (),
        .dbg_mmu_busy      (),
        // Backdoor load port: tied off. The program comes from
        // IMEM_INIT_FILE ($readmemh) alone on real hardware.
        .test_ld_en        (1'b0),
        .test_ld_addr      ('0),
        .test_ld_instr     ('0)
    );
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_on PINCONNECTEMPTY */

    assign led         = dbg_a;
    assign led_halted  = cpu_halted;
    assign led_faulted = cpu_faulted;

endmodule : fpga_top
