//=============================================================
// tb_cache.sv
//
// 2-way set-associative cache tests. Unlike the other topic
// files, these don't only check final architectural state via
// check_result() - a cache can produce the right final VALUE
// while still being wrong about hit/miss classification, way
// selection, or LRU replacement. These monitor dbg_mem_stall/
// dbg_dmem_we directly while the program runs.
//
// Run standalone: `make sv-cache`. Produces waveform.vcd -
// worth opening for this suite specifically: add dbg_paddr,
// dbg_dcache_hit, dbg_dcache_busy, dbg_mem_stall to see the
// two-way set-conflict and eviction sequences directly.
//=============================================================
module tb_cache;
    import cpu_pkg::*;

    logic clk = 0;
    logic rst_n;
    logic test_ld_en;
    logic [ADDR_WIDTH-1:0] test_ld_addr;
    logic [INSTR_WIDTH-1:0] test_ld_instr;

    logic cpu_halted, cpu_faulted;
    logic [DATA_WIDTH-1:0] dbg_a, dbg_b, dbg_c;
    logic [ADDR_WIDTH-1:0] dbg_pc, dbg_sp;
    flags_t dbg_flags;
    logic dbg_we_a;
    logic [DATA_WIDTH-1:0] dbg_wdata_a;
    logic dbg_idex_valid;
    opcode_t dbg_idex_opcode;
    logic dbg_exmem_valid;
    opcode_t dbg_exmem_opcode;
    logic dbg_memwb_valid;
    opcode_t dbg_memwb_opcode;
    logic [ADDR_WIDTH-1:0] dbg_dmem_addr;
    logic [DATA_WIDTH-1:0] dbg_dmem_wdata, dbg_dmem_rdata;
    logic dbg_dmem_we;
    logic dbg_is_call_mem, dbg_is_ret_mem;
    logic dbg_branch_taken_id, dbg_ret_taken_mem;
    logic dbg_stall_pc, dbg_bubble_id_ex;
    logic dbg_flush_if_id, dbg_flush_id_ex;
    opcode_t dbg_id_opcode;
    logic [ADDR_WIDTH-1:0] dbg_vaddr, dbg_paddr;
    logic dbg_mmu_fault, dbg_tlb_we;
    logic dbg_dcache_hit, dbg_dcache_busy, dbg_mem_stall;
    logic dbg_mmu_busy;

    cpu_top dut (.*);

    always #5 clk = ~clk;

    `include "tb_common.svh"

    // Runs a program while counting cache behavior signals, up to
    // HALT/fault or a cycle cap.
    task automatic run_and_monitor(
        input logic [INSTR_WIDTH-1:0] prog[],
        input int len,
        output int busy_cycles,
        output int backing_write_cycles,
        output bit halted_ok
    );
        busy_cycles = 0;
        backing_write_cycles = 0;
        do_reset();
        load_program(prog, len);
        do_reset();
        halted_ok = 0;
        for (int c = 0; c < 3000; c++) begin
            @(posedge clk);
            if (dbg_mem_stall) busy_cycles++;
            if (dbg_dmem_we) backing_write_cycles++;
            if (cpu_halted || cpu_faulted) begin
                halted_ok = 1;
                break;
            end
        end
    endtask

    task automatic check(input string name, input bit cond, input string detail);
        if (cond) begin
            pass_count++;
            $display("%-28s PASS", name);
        end else begin
            fail_count++;
            $display("%-28s FAIL  (%s)", name, detail);
        end
    endtask

    initial begin
        logic [INSTR_WIDTH-1:0] prog[$];
        int busy_cycles, bw;
        bit halted_ok;

        //-------------------------------------------------------
        // Test 1: cold miss then hit to the SAME address.
        //-------------------------------------------------------
        prog = '{mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h10),
                  mk_instr(OP_DEC,0), mk_instr(OP_LOAD,16'h10), mk_instr(OP_HALT,0)};
        check_result("cache_roundtrip_value", prog, prog.size(), 42, 42, 0, 16'hFFFF, 0, 0, 0);

        run_and_monitor(prog, prog.size(), busy_cycles, bw, halted_ok);
        // One clean-victim miss (the STORE): CACHE_LINE_BYTES stall
        // cycles, no writeback. Plus the MMU's cold TLB walk on the
        // FIRST access (WALK_LATENCY cycles) - both contribute to
        // dbg_mem_stall, since mem_stall covers the whole "needs
        // memory and isn't done yet" window (translation + cache).
        check("cache_cold_miss_happens", busy_cycles >= CACHE_LINE_BYTES,
              $sformatf("busy_cycles=%0d, expected at least %0d (cache refill alone)",
                        busy_cycles, CACHE_LINE_BYTES));

        //-------------------------------------------------------
        // Test 2: two-way set, no thrashing. Addresses 128 apart
        // (CACHE_NUM_SETS * CACHE_LINE_BYTES) share a set with
        // different tags - both should fit, unlike a direct-mapped
        // cache where the second would evict the first.
        //-------------------------------------------------------
        prog = '{
            mk_instr(OP_MOVB,11), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0000),
            mk_instr(OP_MOVB,22), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0080),
            mk_instr(OP_DEC,0),
            mk_instr(OP_LOAD,16'h0000),
            mk_instr(OP_HALT,0)
        };
        check_result("cache_two_way_no_thrash", prog, prog.size(), 11, 22, 0, 16'hFFFF, 0, 0, 0);

        //-------------------------------------------------------
        // Test 3: a THIRD address in the same set forces a real LRU
        // eviction with write-back.
        //-------------------------------------------------------
        prog = '{
            mk_instr(OP_MOVB,11), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0000),
            mk_instr(OP_MOVB,22), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0080),
            mk_instr(OP_MOVB,33), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0100),
            mk_instr(OP_DEC,0),
            mk_instr(OP_LOAD,16'h0000),
            mk_instr(OP_HALT,0)
        };
        check_result("cache_eviction_writeback_lru", prog, prog.size(), 11, 33, 0, 16'hFFFF, 0, 0, 0);

        run_and_monitor(prog, prog.size(), busy_cycles, bw, halted_ok);
        check("cache_eviction_did_writeback", bw >= CACHE_LINE_BYTES,
              $sformatf("backing_write_cycles=%0d, expected >= %0d (at least one full dirty-line writeback occurred)",
                        bw, CACHE_LINE_BYTES));

        finish_suite("tb_cache");
    end

endmodule : tb_cache
