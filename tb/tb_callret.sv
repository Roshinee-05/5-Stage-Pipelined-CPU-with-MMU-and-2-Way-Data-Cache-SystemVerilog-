//=============================================================
// tb_callret.sv
// CALL/RET (simple + nested, now internally a 2-byte return-
// address transfer - see CACHE_MMU.md), PUSH/POP, and LOAD/STORE
// round-trips at both a small and a genuinely wide 16-bit address.
// Run standalone: `make sv-callret`. Produces waveform.vcd.
//=============================================================
module tb_callret;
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

    initial begin
        logic [INSTR_WIDTH-1:0] prog[$];

        prog = '{mk_instr(OP_JMP,3), mk_instr(OP_MOVC,16'h99), mk_instr(OP_RET,0), mk_instr(OP_CALL,1), mk_instr(OP_HALT,0)};
        check_result("call_ret_simple", prog, prog.size(), 0, 0, 153, 16'hFFFF, 0, 0, 0);

        prog = '{
            mk_instr(OP_JMP,5),
            mk_instr(OP_MOVB,16'h11),
            mk_instr(OP_CALL,7),
            mk_instr(OP_RET,0),
            mk_instr(OP_NOP,0),
            mk_instr(OP_CALL,1),
            mk_instr(OP_HALT,0),
            mk_instr(OP_MOVC,16'h77),
            mk_instr(OP_RET,0)
        };
        check_result("call_ret_nested", prog, prog.size(), 0, 17, 119, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,16'h66), mk_instr(OP_ADD,0), mk_instr(OP_PUSH,0), mk_instr(OP_DEC,0), mk_instr(OP_POP,0), mk_instr(OP_HALT,0)};
        check_result("push_pop", prog, prog.size(), 102, 102, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h50), mk_instr(OP_DEC,0), mk_instr(OP_LOAD,16'h50), mk_instr(OP_HALT,0)};
        check_result("load_store_roundtrip", prog, prog.size(), 42, 42, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,16'h2A), mk_instr(OP_ADD,0), mk_instr(OP_STORE,16'h1234), mk_instr(OP_DEC,0), mk_instr(OP_LOAD,16'h1234), mk_instr(OP_HALT,0)};
        check_result("load_store_wide_address", prog, prog.size(), 42, 42, 0, 16'hFFFF, 0, 0, 0);

        finish_suite("tb_callret");
    end

endmodule : tb_callret
