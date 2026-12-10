//=============================================================
// tb_hazards.sv
// RAW-hazard stall chain, flags-hazard stall, and the illegal-
// opcode fail-safe path (control_unit's default case).
// Run standalone: `make sv-hazards`. Produces waveform.vcd.
//=============================================================
module tb_hazards;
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

        prog = '{mk_instr(opcode_t'(8'h20),16'hAB), mk_instr(OP_HALT,0)};
        check_result("illegal_opcode", prog, prog.size(), 0, 0, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,1), mk_instr(OP_ADD,0), mk_instr(OP_INC,0), mk_instr(OP_INC,0), mk_instr(OP_DEC,0), mk_instr(OP_HALT,0)};
        check_result("raw_hazard_chain", prog, prog.size(), 2, 1, 0, 16'hFFFF, 0, 0, 0);

        prog = '{mk_instr(OP_MOVB,4), mk_instr(OP_ADD,0), mk_instr(OP_MOVB,4), mk_instr(OP_CMP,0),
                  mk_instr(OP_JZ,6), mk_instr(OP_MOVC,16'hDD), mk_instr(OP_HALT,0)};
        check_result("flags_hazard_chain", prog, prog.size(), 4, 4, 0, 16'hFFFF, 1, 0, 0);

        finish_suite("tb_hazards");
    end

endmodule : tb_hazards
