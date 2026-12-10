//=============================================================
// tb_mmu.sv
//
// MMU-specific tests at the new 256-page / 8-entry-TLB scale:
// identity-mapping default, explicit TLBWR remapping, a
// translation fault, TLBWR bypassing the cache entirely, and
// TLB eviction pressure (more distinct pages touched than the
// TLB has entries, forcing real replacement).
//
// Run standalone: `make sv-mmu`. Produces waveform.vcd -
// worth opening for this suite: add dbg_vaddr, dbg_paddr,
// dbg_mmu_busy, dbg_mmu_fault, dbg_tlb_we to see the walker
// FSM and remap/fault behavior directly.
//=============================================================
module tb_mmu;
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
        bit halted_ok;

        //-------------------------------------------------------
        // Test 1: identity mapping by default (256 pages now, not 4 -
        // implicitly proven by every other test file passing
        // unchanged, but checked explicitly here too).
        //-------------------------------------------------------
        prog = '{mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h10), mk_instr(OP_HALT,0)};
        do_reset();
        load_program(prog, prog.size());
        do_reset();
        for (int c = 0; c < 3000; c++) begin
            @(posedge clk);
            if (dbg_exmem_valid && dbg_exmem_opcode == OP_STORE) begin
                check("mmu_identity_default", dbg_vaddr == dbg_paddr,
                      $sformatf("vaddr=%0d paddr=%0d - should be equal with no TLBWR issued",
                                dbg_vaddr, dbg_paddr));
            end
            if (cpu_halted) break;
        end

        //-------------------------------------------------------
        // Test 2: explicit remap. TLBWR VPN 0 -> PPN 5 (operand
        // encodes {valid, vpn}; B supplies the full 8-bit PPN), then
        // a virtual-page-0 STORE/LOAD round-trips through physical
        // page 5.
        //-------------------------------------------------------
        prog = '{
            mk_instr(OP_MOVB, 5),                        // B = PPN = 5
            mk_instr(OP_TLBWR, {8'd1, 8'd0}),              // {valid=1, vpn=0}
            mk_instr(OP_MOVB, 16'h2A),
            mk_instr(OP_ADD, 0),
            mk_instr(OP_STORE, 16'h0005),                   // virtual page 0, offset 5
            mk_instr(OP_DEC, 0),
            mk_instr(OP_LOAD, 16'h0005),
            mk_instr(OP_HALT, 0)
        };
        check_result("mmu_remap_roundtrip", prog, prog.size(), 42, 42, 0, 16'hFFFF, 0, 0, 0);

        do_reset();
        load_program(prog, prog.size());
        do_reset();
        for (int c = 0; c < 3000; c++) begin
            @(posedge clk);
            if (dbg_exmem_valid && dbg_exmem_opcode == OP_STORE && dbg_vaddr == 5) begin
                logic [ADDR_WIDTH-1:0] expected_paddr;
                expected_paddr = {8'd5, 8'd5}; // ppn=5, offset=5
                check("mmu_remap_translation", dbg_paddr == expected_paddr,
                      $sformatf("vaddr=5 translated to paddr=%0d, expected %0d (ppn=5, offset=5)",
                                dbg_paddr, expected_paddr));
            end
            if (cpu_halted) break;
        end

        //-------------------------------------------------------
        // Test 3: translation fault. Invalidate VPN 3, then access a
        // virtual address in that page - the CPU must fault and
        // halt BEFORE the instruction after the faulting access runs.
        //-------------------------------------------------------
        prog = '{
            mk_instr(OP_MOVB, 0),
            mk_instr(OP_TLBWR, {8'd0, 8'd3}),   // {valid=0, vpn=3}
            mk_instr(OP_LOAD, 16'h0300),          // page 3 - now invalid -> fault
            mk_instr(OP_MOVC, 16'h99),             // must NEVER execute
            mk_instr(OP_HALT, 0)
        };
        do_reset();
        load_program(prog, prog.size());
        do_reset();
        run_to_halt(3000, halted_ok);
        check("mmu_fault_halts_cpu", cpu_faulted && (dbg_c == 0),
              $sformatf("cpu_faulted=%0b dbg_c=%0d - expected faulted=1 and C=0 (MOVC never ran)",
                        cpu_faulted, dbg_c));

        //-------------------------------------------------------
        // Test 4: TLBWR itself must not touch the cache like a
        // memory instruction would - it writes the page table
        // directly and completes same-cycle (once its own RAW
        // dependency on B, if any, is satisfied).
        //-------------------------------------------------------
        prog = '{mk_instr(OP_MOVB, 5), mk_instr(OP_TLBWR, {8'd1, 8'd0}), mk_instr(OP_HALT, 0)};
        do_reset();
        load_program(prog, prog.size());
        do_reset();
        for (int c = 0; c < 3000; c++) begin
            @(posedge clk);
            if (dbg_tlb_we) begin
                check("tlbwr_bypasses_cache", !dbg_dcache_busy,
                      "TLBWR asserted dcache_busy - it should never touch the cache at all");
            end
            if (cpu_halted) break;
        end

        //-------------------------------------------------------
        // Test 5: TLB eviction pressure. TLB holds only 8 entries;
        // touching 10 distinct pages forces round-robin replacement.
        // Re-touching the first page must still translate correctly
        // (via a fresh walk), not return stale/wrong data.
        //-------------------------------------------------------
        prog = '{
            mk_instr(OP_MOVB,1), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h0000),
            mk_instr(OP_STORE,16'h0100), mk_instr(OP_STORE,16'h0200), mk_instr(OP_STORE,16'h0300),
            mk_instr(OP_STORE,16'h0400), mk_instr(OP_STORE,16'h0500), mk_instr(OP_STORE,16'h0600),
            mk_instr(OP_STORE,16'h0700), mk_instr(OP_STORE,16'h0800), mk_instr(OP_STORE,16'h0900),
            mk_instr(OP_DEC,0),
            mk_instr(OP_LOAD,16'h0000),
            mk_instr(OP_HALT,0)
        };
        check_result("mmu_tlb_eviction_pressure", prog, prog.size(), 1, 1, 0, 16'hFFFF, 1, 0, 0);

        finish_suite("tb_mmu");
    end

endmodule : tb_mmu
