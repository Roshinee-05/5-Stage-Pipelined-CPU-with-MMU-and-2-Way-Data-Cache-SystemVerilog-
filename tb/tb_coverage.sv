//=============================================================
// tb_coverage.sv
//
// Dedicated functional-coverage testbench, separate from the
// pass/fail suites - runs a representative mix of programs from
// every other topic file and reports whether every opcode,
// both branch outcomes, every hazard/flush condition, and cache
// hit/miss + MMU walk/remap/fault behavior were all exercised.
//
// Manual bin counters, not covergroup - the simulator used for
// this project does not implement SystemVerilog covergroups
// (confirmed directly, see TESTING.md). If you have access to a
// full SV simulator, this is the file most worth rewriting into
// real covergroup/coverpoint/cross syntax.
//
// Run standalone: `make sv-coverage`.
//=============================================================
module tb_coverage;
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

    int unsigned cov_opcode_hits [opcode_t];

    always @(posedge clk) begin
        if (rst_n && dbg_idex_valid && !dbg_bubble_id_ex)
            cov_opcode_hits[dbg_idex_opcode]++;
    end

    int unsigned cov_jz_taken, cov_jz_not_taken;
    int unsigned cov_jnz_taken, cov_jnz_not_taken;

    always @(posedge clk) begin
        if (rst_n && !dbg_stall_pc) begin
            if (dbg_id_opcode == OP_JZ) begin
                if (dbg_branch_taken_id) cov_jz_taken++; else cov_jz_not_taken++;
            end else if (dbg_id_opcode == OP_JNZ) begin
                if (dbg_branch_taken_id) cov_jnz_taken++; else cov_jnz_not_taken++;
            end
        end
    end

    int unsigned cov_stall_active, cov_flush_ifid_active, cov_flush_idex_active;
    int unsigned cov_call_mem_active, cov_ret_mem_active;
    int unsigned cov_dcache_hit, cov_dcache_miss, cov_mem_stall_active;
    int unsigned cov_tlbwr_active, cov_mmu_fault_active, cov_mmu_busy_active;

    always @(posedge clk) begin
        if (rst_n) begin
            if (dbg_stall_pc)       cov_stall_active++;
            if (dbg_flush_if_id)    cov_flush_ifid_active++;
            if (dbg_flush_id_ex)    cov_flush_idex_active++;
            if (dbg_is_call_mem)    cov_call_mem_active++;
            if (dbg_is_ret_mem)     cov_ret_mem_active++;
            if (dbg_mem_stall)      cov_mem_stall_active++;
            if (dbg_tlb_we)         cov_tlbwr_active++;
            if (dbg_mmu_fault)      cov_mmu_fault_active++;
            if (dbg_mmu_busy)       cov_mmu_busy_active++;
            if (dbg_exmem_valid &&
                (dbg_exmem_opcode inside {OP_LOAD, OP_STORE, OP_PUSH, OP_POP}) &&
                !dbg_mem_stall) begin
                if (dbg_dcache_hit) cov_dcache_hit++; else cov_dcache_miss++;
            end
        end
    end

    function automatic void report_coverage();
        int unsigned opcodes_hit;
        opcode_t op;
        int op_valid;

        $display("\n--- Functional coverage (across every program below) ---");

        opcodes_hit = 0;
        op_valid = cov_opcode_hits.first(op);
        while (op_valid != 0) begin
            if (cov_opcode_hits[op] > 0) begin
                if (op inside {[OP_NOP:OP_TLBWR], OP_HALT})
                    opcodes_hit++;
                else
                    $display("  (raw passthrough of undefined opcode 0x%0h also observed)", op);
            end
            op_valid = cov_opcode_hits.next(op);
        end
        $display("opcode bins hit           : %0d / 23", opcodes_hit);
        $display("JZ  taken/not-taken       : %0d / %0d  (both seen: %0s)",
                  cov_jz_taken, cov_jz_not_taken,
                  (cov_jz_taken > 0 && cov_jz_not_taken > 0) ? "YES" : "NO");
        $display("JNZ taken/not-taken       : %0d / %0d  (both seen: %0s)",
                  cov_jnz_taken, cov_jnz_not_taken,
                  (cov_jnz_taken > 0 && cov_jnz_not_taken > 0) ? "YES" : "NO");
        $display("RAW/mem stall fired       : %0s (%0d cycles)",
                  (cov_stall_active > 0) ? "YES" : "NO", cov_stall_active);
        $display("1-cycle flush (if_id)     : %0s (%0d cycles)",
                  (cov_flush_ifid_active > 0) ? "YES" : "NO", cov_flush_ifid_active);
        $display("3-cycle flush (id_ex)     : %0s (%0d cycles)",
                  (cov_flush_idex_active > 0) ? "YES" : "NO", cov_flush_idex_active);
        $display("CALL stack push fired     : %0s (%0d cycles)",
                  (cov_call_mem_active > 0) ? "YES" : "NO", cov_call_mem_active);
        $display("RET stack pop fired       : %0s (%0d cycles)",
                  (cov_ret_mem_active > 0) ? "YES" : "NO", cov_ret_mem_active);
        $display("Cache miss (mem_stall)    : %0s (%0d cycles)",
                  (cov_mem_stall_active > 0) ? "YES" : "NO", cov_mem_stall_active);
        $display("Cache hit vs miss seen    : hits=%0d misses=%0d (both seen: %0s)",
                  cov_dcache_hit, cov_dcache_miss,
                  (cov_dcache_hit > 0 && cov_dcache_miss > 0) ? "YES" : "NO");
        $display("MMU walker busy           : %0s (%0d cycles)",
                  (cov_mmu_busy_active > 0) ? "YES" : "NO", cov_mmu_busy_active);
        $display("TLBWR executed            : %0s (%0d cycles)",
                  (cov_tlbwr_active > 0) ? "YES" : "NO", cov_tlbwr_active);
        $display("MMU fault triggered       : %0s (%0d cycles)",
                  (cov_mmu_fault_active > 0) ? "YES" : "NO", cov_mmu_fault_active);
    endfunction

    initial begin
        logic [INSTR_WIDTH-1:0] prog[$];
        bit halted_ok;

        prog = '{mk_instr(OP_MOVB,16'h37), mk_instr(OP_MOVC,16'h59), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,200), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,100), mk_instr(OP_ADD,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,3), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,5), mk_instr(OP_SUB,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,16'h3C), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0F), mk_instr(OP_AND,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,16'h30), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0C), mk_instr(OP_OR,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,16'hFF), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0F), mk_instr(OP_XOR,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,16'h0F), mk_instr(OP_ADD,0), mk_instr(OP_NOT,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,255), mk_instr(OP_ADD,0), mk_instr(OP_INC,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_DEC,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,7), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,7), mk_instr(OP_CMP,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_JMP,2), mk_instr(OP_MOVC,16'hAA), mk_instr(OP_MOVC,16'h55), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,5), mk_instr(OP_CMP,0), mk_instr(OP_JZ,6), mk_instr(OP_MOVC,16'hAA), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,3), mk_instr(OP_CMP,0), mk_instr(OP_JZ,6), mk_instr(OP_MOVC,16'hAA), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,3), mk_instr(OP_CMP,0), mk_instr(OP_JNZ,6), mk_instr(OP_MOVC,16'hAA), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,5), mk_instr(OP_CMP,0), mk_instr(OP_JNZ,6), mk_instr(OP_MOVC,16'hAA), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_JMP,3), mk_instr(OP_MOVC,16'h99), mk_instr(OP_RET,0), mk_instr(OP_CALL,1), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_JMP,5), mk_instr(OP_MOVB,16'h11), mk_instr(OP_CALL,7), mk_instr(OP_RET,0), mk_instr(OP_NOP,0), mk_instr(OP_CALL,1), mk_instr(OP_HALT,0), mk_instr(OP_MOVC,16'h77), mk_instr(OP_RET,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,16'h66), mk_instr(OP_ADD,0), mk_instr(OP_PUSH,0), mk_instr(OP_DEC,0), mk_instr(OP_POP,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(opcode_t'(8'h20),16'hAB), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,1), mk_instr(OP_ADD,0), mk_instr(OP_INC,0), mk_instr(OP_INC,0), mk_instr(OP_DEC,0), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        // Cache: miss, hit, two-way, eviction/writeback
        prog = '{mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h10), mk_instr(OP_DEC,0), mk_instr(OP_LOAD,16'h10), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,11),mk_instr(OP_ADD,0),mk_instr(OP_STORE,16'h0),mk_instr(OP_MOVB,22),mk_instr(OP_ADD,0),mk_instr(OP_STORE,16'h80),mk_instr(OP_MOVB,33),mk_instr(OP_ADD,0),mk_instr(OP_STORE,16'h100),mk_instr(OP_DEC,0),mk_instr(OP_LOAD,16'h0),mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        // MMU: TLBWR, remap, fault, eviction pressure
        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_TLBWR,{8'd1,8'd0}), mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h5), mk_instr(OP_DEC,0), mk_instr(OP_LOAD,16'h5), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,0), mk_instr(OP_TLBWR,{8'd0,8'd3}), mk_instr(OP_LOAD,16'h300), mk_instr(OP_MOVC,16'h99), mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);
        prog = '{mk_instr(OP_MOVB,1),mk_instr(OP_ADD,0),mk_instr(OP_STORE,16'h0),mk_instr(OP_STORE,16'h100),mk_instr(OP_STORE,16'h200),mk_instr(OP_STORE,16'h300),mk_instr(OP_STORE,16'h400),mk_instr(OP_STORE,16'h500),mk_instr(OP_STORE,16'h600),mk_instr(OP_STORE,16'h700),mk_instr(OP_STORE,16'h800),mk_instr(OP_STORE,16'h900),mk_instr(OP_DEC,0),mk_instr(OP_LOAD,16'h0),mk_instr(OP_HALT,0)}; do_reset(); load_program(prog,prog.size()); do_reset(); run_to_halt(3000, halted_ok);

        report_coverage();
        $display("\n[tb_coverage] done (no pass/fail here - see the other 6 testbenches for that).\n");
        $finish;
    end

endmodule : tb_coverage
