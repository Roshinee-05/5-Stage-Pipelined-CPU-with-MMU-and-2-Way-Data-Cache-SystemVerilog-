//=============================================================
// tb_alu.sv
// ALU-instruction directed tests: MOVB/MOVC, ADD/SUB/AND/OR/XOR/
// NOT/INC/DEC/CMP, including carry/borrow/zero/negative flag edge
// cases. Programs built with cpu_pkg::mk_instr() rather than
// hand-packed hex, to avoid transcription errors at the wider
// (24-bit) instruction encoding.
// Run standalone: `make sv-alu`
//=============================================================
module tb_alu;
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

    always #5 clk <= ~clk;

    `include "tb_common.svh"

    initial begin
        logic [INSTR_WIDTH-1:0] prog[$];

        prog = '{mk_instr(OP_MOVB,16'h0037), mk_instr(OP_MOVC,16'h0059), mk_instr(OP_HALT,0)};
        check_result("movb_movc", prog, prog.size(), 0, 55, 89, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,10), mk_instr(OP_ADD,0), mk_instr(OP_HALT,0)};
        check_result("add_basic", prog, prog.size(), 10, 10, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,200), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,100), mk_instr(OP_ADD,0), mk_instr(OP_HALT,0)};
        check_result("add_carry", prog, prog.size(), 44, 100, 0, 16'hFFFF, 0, 1, 0);

        prog = '{mk_instr(OP_MOVB,5), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,3), mk_instr(OP_SUB,0), mk_instr(OP_HALT,0)};
        check_result("sub_no_borrow", prog, prog.size(), 2, 3, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,3), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,5), mk_instr(OP_SUB,0), mk_instr(OP_HALT,0)};
        check_result("sub_borrow", prog, prog.size(), 254, 5, 0, 16'hFFFF, 0, 1, 1);

        prog = '{mk_instr(OP_MOVB,16'h3C), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0F), mk_instr(OP_AND,0), mk_instr(OP_HALT,0)};
        check_result("and_op", prog, prog.size(), 12, 15, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,16'h30), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0C), mk_instr(OP_OR,0), mk_instr(OP_HALT,0)};
        check_result("or_op", prog, prog.size(), 60, 12, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,16'hFF), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,16'h0F), mk_instr(OP_XOR,0), mk_instr(OP_HALT,0)};
        check_result("xor_op", prog, prog.size(), 240, 15, 0, 16'hFFFF, 0, 0, 1);

        prog = '{mk_instr(OP_MOVB,16'h0F), mk_instr(OP_ADD,0), mk_instr(OP_NOT,0), mk_instr(OP_HALT,0)};
        check_result("not_op", prog, prog.size(), 240, 15, 0, 16'hFFFF, 0, 0, 1);

        prog = '{mk_instr(OP_MOVB,9), mk_instr(OP_ADD,0), mk_instr(OP_INC,0), mk_instr(OP_HALT,0)};
        check_result("inc_basic", prog, prog.size(), 10, 9, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,255), mk_instr(OP_ADD,0), mk_instr(OP_INC,0), mk_instr(OP_HALT,0)};
        check_result("inc_overflow", prog, prog.size(), 0, 255, 0, 16'hFFFF, 1, 1, 0);

        prog = '{mk_instr(OP_MOVB,9), mk_instr(OP_ADD,0), mk_instr(OP_DEC,0), mk_instr(OP_HALT,0)};
        check_result("dec_basic", prog, prog.size(), 8, 9, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_DEC,0), mk_instr(OP_HALT,0)};
        check_result("dec_underflow", prog, prog.size(), 255, 0, 0, 16'hFFFF, 0, 1, 1);

        prog = '{mk_instr(OP_MOVB,7), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,7), mk_instr(OP_CMP,0), mk_instr(OP_HALT,0)};
        check_result("cmp_equal", prog, prog.size(), 7, 7, 0, 16'hFFFF, 1, 0, 0);

        prog = '{mk_instr(OP_MOVB,7), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,3), mk_instr(OP_CMP,0), mk_instr(OP_HALT,0)};
        check_result("cmp_not_equal", prog, prog.size(), 7, 3, 0, 16'hFFFF, 0, 0, 0);

        finish_suite("tb_alu");
    end

endmodule : tb_alu
