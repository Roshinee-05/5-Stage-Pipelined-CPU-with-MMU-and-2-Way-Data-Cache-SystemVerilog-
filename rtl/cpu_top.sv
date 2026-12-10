//=============================================================
// cpu_top.sv
// 5-stage pipelined 8-bit accumulator CPU, with an MMU + data
// cache in front of the data-memory path.
//
// Pipeline: IF -> ID -> EX -> MEM -> WB
//
// Hazard strategy (see hazard_unit.sv for RAW/control hazards,
// CACHE_MMU.md for the cache-miss structural hazard added here):
//   - RAW hazards: STALL (no forwarding). Extend with forwarding
//     as a follow-up once this version is verified.
//   - JMP/JZ/JNZ/CALL: absolute addressing, target known in ID,
//     1-cycle branch penalty (flush IF/ID + ID/EX).
//   - RET: target comes off the stack (through the cache, so its
//     own timing depends on cache hit/miss too), not known until
//     MEM, 3-cycle-minimum penalty (flush IF/ID + ID/EX + EX/MEM).
//   - Cache miss (structural): the MEM stage may take several
//     extra cycles for a LOAD/STORE/PUSH/POP/CALL/RET on a miss.
//     This HOLDS (not bubbles/flushes) if_id/id_ex/ex_mem - the
//     in-flight instructions are stuck waiting, not discarded.
//     See id_ex_reg.sv / ex_mem_reg.sv for why "hold" had to be
//     added as a behavior distinct from "bubble".
//
// Every data-memory access (LOAD/STORE/PUSH/POP/CALL/RET's stack
// access) goes: virtual address -> mmu (translation) -> dcache
// (hit/miss) -> dmem (physical backing store). TLBWR reprograms
// the MMU directly and never touches the cache.
//
// Stack pointer is architectural state updated in MEM stage, in
// program order, exactly once per instruction (gated by the
// access actually completing - see mem_access_done) - safe without
// forwarding because only one instruction occupies MEM per cycle.
//=============================================================
module cpu_top
    import cpu_pkg::*;
#(
    parameter string IMEM_INIT_FILE = "sim/program.hex"
)(
    input  logic clk,
    input  logic rst_n,
    output logic cpu_halted,      // HALT has retired through WB
    output logic cpu_faulted,     // an MMU translation fault occurred (unhandled - see CACHE_MMU.md)
    // debug/testbench visibility
    output logic [DATA_WIDTH-1:0] dbg_a,
    output logic [DATA_WIDTH-1:0] dbg_b,
    output logic [DATA_WIDTH-1:0] dbg_c,
    output logic [ADDR_WIDTH-1:0] dbg_pc,
    output logic [ADDR_WIDTH-1:0] dbg_sp,
    output flags_t                 dbg_flags,
    // Writeback tap - lets a testbench build a self-checking
    // scoreboard without needing to peek into hierarchy.
    output logic                   dbg_we_a,
    output logic [DATA_WIDTH-1:0]  dbg_wdata_a,
    // Per-stage valid/opcode - useful for verifying stall/flush
    // behavior (e.g. "did the hazard actually insert a bubble here").
    output logic                   dbg_idex_valid,
    output opcode_t                dbg_idex_opcode,
    output logic                   dbg_exmem_valid,
    output opcode_t                dbg_exmem_opcode,
    output logic                   dbg_memwb_valid,
    output opcode_t                dbg_memwb_opcode,
    // Backing (physical) memory tap - only active during a cache
    // miss's writeback/refill burst, not on every access.
    output logic [ADDR_WIDTH-1:0]  dbg_dmem_addr,
    output logic [DATA_WIDTH-1:0]  dbg_dmem_wdata,
    output logic [DATA_WIDTH-1:0]  dbg_dmem_rdata,
    output logic                   dbg_dmem_we,
    output logic                   dbg_is_call_mem,
    output logic                   dbg_is_ret_mem,
    output logic                   dbg_branch_taken_id,
    output logic                   dbg_ret_taken_mem,
    output logic                   dbg_stall_pc,
    output logic                   dbg_bubble_id_ex,
    output logic                   dbg_flush_if_id,
    output logic                   dbg_flush_id_ex,
    output opcode_t                dbg_id_opcode,
    // MMU / cache visibility
    output logic [ADDR_WIDTH-1:0]  dbg_vaddr,
    output logic [ADDR_WIDTH-1:0]  dbg_paddr,
    output logic                   dbg_mmu_fault,
    output logic                   dbg_tlb_we,
    output logic                   dbg_dcache_hit,
    output logic                   dbg_dcache_busy,
    output logic                   dbg_mem_stall,
    output logic                   dbg_mmu_busy,
    // Backdoor program-load port for the testbench - lets many
    // different test programs run against one compiled binary
    // without recompiling per test. See imem.sv.
    input  logic                   test_ld_en,
    input  logic [ADDR_WIDTH-1:0]  test_ld_addr,
    input  logic [INSTR_WIDTH-1:0] test_ld_instr
);

    //-----------------------------------------------------------
    // Shared architectural state
    //-----------------------------------------------------------
    logic [ADDR_WIDTH-1:0] pc_reg, pc_next;
    logic [ADDR_WIDTH-1:0] sp_reg;
    logic                  halt_seen;

    logic [DATA_WIDTH-1:0] rf_a, rf_b, rf_c;
    flags_t                rf_flags;

    logic                  we_a, we_b, we_c, we_flags;
    logic [DATA_WIDTH-1:0] wdata_a, wdata_b, wdata_c;
    flags_t                wflags;

    regfile u_regfile (
        .clk       (clk),
        .rst_n     (rst_n),
        .we_a      (we_a),
        .wdata_a   (wdata_a),
        .we_b      (we_b),
        .wdata_b   (wdata_b),
        .we_c      (we_c),
        .wdata_c   (wdata_c),
        .we_flags  (we_flags),
        .wflags    (wflags),
        .a_out     (rf_a),
        .b_out     (rf_b),
        .c_out     (rf_c),
        .flags_out (rf_flags)
    );

    //-----------------------------------------------------------
    // IF stage
    //-----------------------------------------------------------
    logic [INSTR_WIDTH-1:0] if_instr;

    imem #(.INIT_FILE(IMEM_INIT_FILE)) u_imem (
        .clk      (clk),
        .addr     (pc_reg),
        .instr    (if_instr),
        .ld_en    (test_ld_en),
        .ld_addr  (test_ld_addr),
        .ld_instr (test_ld_instr)
    );

    if_id_t if_id_in, if_id;

    assign if_id_in.instr = if_instr;
    assign if_id_in.pc    = pc_reg;
    assign if_id_in.valid = rst_n;

    //-----------------------------------------------------------
    // ID stage (combinational decode of if_id, feeds id_ex_reg)
    //-----------------------------------------------------------
    opcode_t id_opcode;
    ctrl_t   id_ctrl;

    assign id_opcode = opcode_t'(if_id.instr[INSTR_WIDTH-1 -: 8]);

    control_unit u_control (
        .opcode (id_opcode),
        .ctrl   (id_ctrl)
    );

    logic                  branch_taken_id_raw;
    logic                  branch_taken_id;
    logic [ADDR_WIDTH-1:0] branch_target_id;

    assign branch_target_id = if_id.instr[OPERAND_WIDTH-1:0];

    always_comb begin
        branch_taken_id_raw = 1'b0;
        if (if_id.valid && id_ctrl.is_branch) begin
            unique case (id_ctrl.branch_type)
                BR_JMP:  branch_taken_id_raw = 1'b1;
                BR_JZ:   branch_taken_id_raw = rf_flags.z;
                BR_JNZ:  branch_taken_id_raw = ~rf_flags.z;
                BR_CALL: branch_taken_id_raw = 1'b1;
                default: branch_taken_id_raw = 1'b0; // BR_RET resolves later, in MEM
            endcase
        end
    end

    // branch_taken_id_raw reads rf_flags (and, for other instructions,
    // would read rf_a/rf_b) combinationally off the CURRENT regfile
    // state - which is exactly what the hazard unit is checking is
    // safe to do. If a RAW hazard is active (e.g. JZ/JNZ landing
    // right behind the CMP/ALU op that sets the flag it needs), the
    // regfile hasn't been updated yet and branch_taken_id_raw would
    // resolve off stale data. Gate the *acted-upon* branch decision
    // by "no stall in progress" so a stalled branch simply waits
    // and re-evaluates next cycle with correct data, instead of
    // firing a flush/PC-redirect off a wrong answer.
    assign branch_taken_id = branch_taken_id_raw && !stall_pc;

    id_ex_t id_ex_in, id_ex;

    assign id_ex_in.opcode = id_opcode;
    assign id_ex_in.operand = if_id.instr[OPERAND_WIDTH-1:0];
    assign id_ex_in.pc     = if_id.pc;
    assign id_ex_in.a_val  = rf_a;
    assign id_ex_in.b_val  = rf_b;
    assign id_ex_in.c_val  = rf_c;
    assign id_ex_in.flags  = rf_flags;
    assign id_ex_in.ctrl   = id_ctrl;
    assign id_ex_in.valid  = if_id.valid;

    //-----------------------------------------------------------
    // Hazard unit
    //-----------------------------------------------------------
    ex_mem_t ex_mem;
    mem_wb_t mem_wb;

    logic hazard_stall_pc, bubble_id_ex;
    logic flush_if_id, flush_id_ex, flush_ex_mem;
    logic ret_taken_mem;
    logic mem_stall;                      // cache-miss structural stall, defined in MEM section below
    logic stall_pc;                       // combined: hazard OR cache-miss stall

    hazard_unit u_hazard (
        .if_id           (if_id),
        .id_ctrl         (id_ctrl),
        .id_ex           (id_ex),
        .ex_mem          (ex_mem),
        .mem_wb          (mem_wb),
        .branch_taken_id (branch_taken_id),
        .ret_taken_mem   (ret_taken_mem),
        .stall_pc        (hazard_stall_pc),
        .bubble_id_ex    (bubble_id_ex),
        .flush_if_id     (flush_if_id),
        .flush_id_ex     (flush_id_ex),
        .flush_ex_mem    (flush_ex_mem)
    );

    assign stall_pc = hazard_stall_pc | mem_stall;

    //-----------------------------------------------------------
    // PC update
    //-----------------------------------------------------------
    logic [ADDR_WIDTH-1:0] ret_target;

    assign pc_next = ret_taken_mem   ? ret_target :
                      branch_taken_id ? branch_target_id :
                      pc_reg + 1'b1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pc_reg <= '0;
        else if (stopped)
            pc_reg <= pc_reg;                       // frozen after HALT or an MMU fault
        else if (ret_taken_mem || branch_taken_id)
            pc_reg <= pc_next;                       // control hazard wins over stall
        else if (!stall_pc)
            pc_reg <= pc_next;
        // else: hold (RAW-hazard or cache-miss stall)
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            halt_seen <= 1'b0;
        else if (if_id.valid && id_ctrl.is_halt)
            halt_seen <= 1'b1;
    end

    // mmu_fault_seen/stopped are driven from signals defined in the
    // MEM section below (dcache_req_valid_raw, mmu_fault) - declared
    // here since pc_reg's always_ff above references `stopped`.
    // SystemVerilog resolves this fine (net declaration order
    // doesn't matter for continuous/always logic), but if you're
    // reading top-to-bottom: keep going, the MEM section explains
    // where mmu_fault comes from.
    logic mmu_fault_seen;
    logic stopped;
    assign stopped = halt_seen || mmu_fault_seen;
    assign cpu_faulted = mmu_fault_seen;

    //-----------------------------------------------------------
    // Pipeline registers: IF/ID, ID/EX
    //-----------------------------------------------------------
    if_id_reg u_if_id_reg (
        .clk        (clk),
        .rst_n      (rst_n),
        .stall      (stall_pc),
        .flush      (flush_if_id),
        .in_bundle  (if_id_in),
        .out_bundle (if_id)
    );

    id_ex_reg u_id_ex_reg (
        .clk        (clk),
        .rst_n      (rst_n),
        .bubble     (bubble_id_ex),
        .hold       (mem_stall),
        .flush      (flush_id_ex),
        .in_bundle  (id_ex_in),
        .out_bundle (id_ex)
    );

    //-----------------------------------------------------------
    // EX stage
    //-----------------------------------------------------------
    logic [DATA_WIDTH-1:0] alu_result;
    flags_t                alu_flags;

    alu u_alu (
        .a         (id_ex.a_val),
        .b         (id_ex.b_val),
        .op        (id_ex.ctrl.alu_op),
        .result    (alu_result),
        .flags_out (alu_flags)
    );

    ex_mem_t ex_mem_in;

    assign ex_mem_in.opcode     = id_ex.opcode;
    assign ex_mem_in.operand    = id_ex.operand;
    assign ex_mem_in.pc         = id_ex.pc;
    assign ex_mem_in.alu_result = alu_result;
    // MOVB/MOVC write their immediate into B/C - reuse the b_val/
    // c_val carry-through fields for that value. B/C are only 8
    // bits wide, so only the low 8 bits of the (now 16-bit) operand
    // field are ever used for an immediate load - explicit here
    // rather than relying on an implicit truncation.
    assign ex_mem_in.b_val      = (id_ex.opcode == OP_MOVB) ? id_ex.operand[DATA_WIDTH-1:0] : id_ex.b_val;
    assign ex_mem_in.c_val      = (id_ex.opcode == OP_MOVC) ? id_ex.operand[DATA_WIDTH-1:0] : id_ex.c_val;
    assign ex_mem_in.flags      = id_ex.flags;
    assign ex_mem_in.flags_new  = alu_flags;
    assign ex_mem_in.ctrl       = id_ex.ctrl;
    assign ex_mem_in.valid      = id_ex.valid;

    ex_mem_reg u_ex_mem_reg (
        .clk        (clk),
        .rst_n      (rst_n),
        .flush      (flush_ex_mem),
        .hold       (mem_stall),
        .in_bundle  (ex_mem_in),
        .out_bundle (ex_mem)
    );

    //-----------------------------------------------------------
    // MEM stage
    //-----------------------------------------------------------
    logic                  is_call_mem, is_ret_mem, call_ret_active;
    logic [ADDR_WIDTH-1:0] vaddr;

    assign is_call_mem     = ex_mem.ctrl.is_branch && (ex_mem.ctrl.branch_type == BR_CALL);
    assign is_ret_mem      = ex_mem.ctrl.is_branch && (ex_mem.ctrl.branch_type == BR_RET);
    assign call_ret_active = is_call_mem || is_ret_mem;

    // CALL/RET push/pop a 16-bit return address - two bytes - which
    // no longer fits in one memory word now that ADDR_WIDTH (16)
    // exceeds DATA_WIDTH (8). Unlike PUSH/POP (which move a single
    // 8-bit accumulator value and need only one access), CALL/RET
    // need two SEPARATE byte-wide transactions, each with its own
    // address and its own translation/cache handling - sequenced
    // here with a small byte-index state layered on top of (not
    // replacing) the existing per-transaction MMU+cache pipeline.
    //
    // Layout: low byte at SP, high byte at SP-1 (CALL decrements SP
    // by 2 total); RET reads them back from SP+1 (high) and SP+2
    // (low), consistent with that layout, and increments SP by 2.
    logic       call_ret_byte_idx;         // 0 = first byte, 1 = second byte
    logic [DATA_WIDTH-1:0] call_ret_high_byte_latch;  // RET: holds the high byte between accesses
    logic [ADDR_WIDTH-1:0] pc_ret;
    assign pc_ret = ex_mem.pc + 1'b1;

    // Virtual address for whichever kind of data access this
    // instruction needs. The stack lives in virtual memory too -
    // PUSH/POP/CALL/RET's SP-based addresses go through the MMU
    // exactly like a LOAD/STORE operand does.
    always_comb begin
        if (ex_mem.ctrl.mem_read || ex_mem.ctrl.mem_write)
            vaddr = ex_mem.operand;
        else if (ex_mem.ctrl.is_push)
            vaddr = sp_reg;
        else if (is_call_mem)
            vaddr = (call_ret_byte_idx == 1'b0) ? sp_reg : (sp_reg - 1'b1);
        else if (ex_mem.ctrl.is_pop)
            vaddr = sp_reg + 1'b1;
        else if (is_ret_mem)
            vaddr = (call_ret_byte_idx == 1'b0) ? (sp_reg + 1'b1) : (sp_reg + ADDR_WIDTH'(2));
        else
            vaddr = '0;
    end

    // Does this instruction need a data-memory access at all? (Used
    // to gate the MMU translation request and the cache request -
    // an ALU-only instruction, a branch, or TLBWR itself should
    // never touch either.)
    logic dcache_req_valid_raw;
    assign dcache_req_valid_raw = ex_mem.valid &&
        (ex_mem.ctrl.mem_read || ex_mem.ctrl.mem_write || ex_mem.ctrl.is_push ||
         ex_mem.ctrl.is_pop || call_ret_active);

    //-----------------------------------------------------------
    // MMU
    //-----------------------------------------------------------
    logic [ADDR_WIDTH-1:0] paddr;
    logic                   mmu_fault;
    logic                   mmu_busy;
    logic                   tlbwr_we;
    logic [VPN_WIDTH-1:0]   tlbwr_vpn;
    pte_t                    tlbwr_pte;

    // TLBWR encoding: operand[VPN_WIDTH-1:0] = target VPN,
    // operand[VPN_WIDTH] = valid bit, B[VPN_WIDTH-1:0] = PPN (B is
    // exactly VPN_WIDTH bits wide, so the whole register is used).
    // This WRITES THE PAGE TABLE, not the TLB directly - see
    // cpu_pkg.sv's OP_TLBWR comment and mmu.sv's header for why.
    assign tlbwr_we        = ex_mem.valid && ex_mem.ctrl.is_tlbwr;
    assign tlbwr_vpn        = ex_mem.operand[VPN_WIDTH-1:0];
    assign tlbwr_pte.valid  = ex_mem.operand[VPN_WIDTH];
    assign tlbwr_pte.ppn    = ex_mem.b_val[VPN_WIDTH-1:0];

    mmu u_mmu (
        .clk        (clk),
        .rst_n      (rst_n),
        .req_valid  (dcache_req_valid_raw),
        .vaddr      (vaddr),
        .paddr      (paddr),
        .fault      (mmu_fault),
        .busy       (mmu_busy),
        .tlbwr_we   (tlbwr_we),
        .tlbwr_vpn  (tlbwr_vpn),
        .tlbwr_pte  (tlbwr_pte)
    );

    // Translation may now take multiple cycles (a TLB miss on a
    // validly-mapped page triggers a hardware page-table walk - see
    // mmu.sv). The cache must never be asked to do anything using a
    // still-resolving (or faulted) paddr, so the request to it is
    // gated on translation being FULLY done, not just requested.
    logic translation_done;
    assign translation_done = !mmu_busy;

    logic dcache_req_valid;
    assign dcache_req_valid = dcache_req_valid_raw && translation_done && !mmu_fault;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mmu_fault_seen <= 1'b0;
        else if (dcache_req_valid_raw && translation_done && mmu_fault)
            mmu_fault_seen <= 1'b1;
    end

    //-----------------------------------------------------------
    // Data cache
    //-----------------------------------------------------------
    logic                   dcache_req_we;
    logic [DATA_WIDTH-1:0]  dcache_req_wdata;
    logic [DATA_WIDTH-1:0]  dcache_rdata;
    logic                   dcache_busy;
    logic                   dcache_hit;

    assign dcache_req_we = ex_mem.ctrl.mem_write || ex_mem.ctrl.is_push || is_call_mem;

    always_comb begin
        if (ex_mem.ctrl.mem_write || ex_mem.ctrl.is_push)
            dcache_req_wdata = ex_mem.alu_result;   // A passthrough
        else if (is_call_mem)
            dcache_req_wdata = (call_ret_byte_idx == 1'b0) ? pc_ret[DATA_WIDTH-1:0]
                                                             : pc_ret[ADDR_WIDTH-1:DATA_WIDTH];
        else
            dcache_req_wdata = '0;
    end

    logic [ADDR_WIDTH-1:0] dmem_addr;
    logic [DATA_WIDTH-1:0] dmem_wdata, dmem_rdata;
    logic                  dmem_we;

    dcache u_dcache (
        .clk       (clk),
        .rst_n     (rst_n),
        .req_valid (dcache_req_valid),
        .req_we    (dcache_req_we),
        .req_addr  (paddr),
        .req_wdata (dcache_req_wdata),
        .rdata     (dcache_rdata),
        .busy      (dcache_busy),
        .hit       (dcache_hit),
        .mem_addr  (dmem_addr),
        .mem_wdata (dmem_wdata),
        .mem_we    (dmem_we),
        .mem_rdata (dmem_rdata)
    );

    dmem u_dmem (
        .clk   (clk),
        .addr  (dmem_addr),
        .wdata (dmem_wdata),
        .we    (dmem_we),
        .rdata (dmem_rdata)
    );

    // single_byte_done: the CURRENT byte-wide cache transaction (if
    // any) is finished - the same completion condition as before,
    // just renamed since CALL/RET now need this to fire TWICE.
    logic single_byte_done;
    assign single_byte_done = !dcache_req_valid_raw ||
                               (translation_done && (mmu_fault || !dcache_busy));

    // mem_access_done: the WHOLE instruction is finished. For
    // everything except CALL/RET this is just single_byte_done; for
    // CALL/RET it additionally requires the SECOND byte transaction
    // to have completed (call_ret_byte_idx == 1).
    logic mem_access_done;
    assign mem_access_done = call_ret_active ?
                              (single_byte_done && (call_ret_byte_idx == 1'b1)) :
                              single_byte_done;

    // mem_stall: the structural hazard, now covering both the MMU
    // walk and the cache's own miss handling (and, for CALL/RET,
    // both byte transactions) uniformly - "needs memory and isn't
    // fully done yet".
    assign mem_stall = dcache_req_valid_raw && !mem_access_done;

    // Byte-index sequencer: advances 0 -> 1 when the first byte's
    // transaction completes, resets to 0 once the second completes
    // (i.e. once the whole CALL/RET is done and about to leave MEM).
    // RET additionally latches its high byte here, since it arrives
    // one cycle before the low byte it must be combined with.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            call_ret_byte_idx       <= 1'b0;
            call_ret_high_byte_latch <= '0;
        end else if (ex_mem.valid && call_ret_active && single_byte_done) begin
            if (call_ret_byte_idx == 1'b0) begin
                if (is_ret_mem) call_ret_high_byte_latch <= dcache_rdata;
                call_ret_byte_idx <= 1'b1;
            end else begin
                call_ret_byte_idx <= 1'b0;
            end
        end
    end

    // ret_target only needs to be correct on the cycle mem_access_done
    // fires for a RET (byte_idx==1, single_byte_done) - at that exact
    // moment dcache_rdata holds the just-arrived LOW byte and
    // call_ret_high_byte_latch already holds the HIGH byte latched
    // one cycle earlier.
    assign ret_taken_mem = ex_mem.valid && is_ret_mem && mem_access_done;
    assign ret_target    = {call_ret_high_byte_latch, dcache_rdata};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            sp_reg <= DMEM_DEPTH[ADDR_WIDTH-1:0] - 1'b1;
        else if (ex_mem.valid && mem_access_done) begin
            if (ex_mem.ctrl.is_push)
                sp_reg <= sp_reg - 1'b1;
            else if (is_call_mem)
                sp_reg <= sp_reg - ADDR_WIDTH'(2);
            else if (ex_mem.ctrl.is_pop)
                sp_reg <= sp_reg + 1'b1;
            else if (is_ret_mem)
                sp_reg <= sp_reg + ADDR_WIDTH'(2);
        end
    end

    logic [DATA_WIDTH-1:0] wb_data_a_mux;

    assign wb_data_a_mux = (ex_mem.ctrl.mem_read || ex_mem.ctrl.is_pop) ?
                            dcache_rdata : ex_mem.alu_result;

    mem_wb_t mem_wb_in;

    assign mem_wb_in.opcode    = ex_mem.opcode;
    assign mem_wb_in.wb_data_a = wb_data_a_mux;
    assign mem_wb_in.b_val     = ex_mem.b_val;
    assign mem_wb_in.c_val     = ex_mem.c_val;
    assign mem_wb_in.flags     = ex_mem.flags_new;
    assign mem_wb_in.ctrl      = ex_mem.ctrl;
    // Only "complete" (and eligible to commit at WB) once any
    // memory access this instruction needed has actually finished -
    // see mem_access_done above.
    assign mem_wb_in.valid     = ex_mem.valid && mem_access_done;

    mem_wb_reg u_mem_wb_reg (
        .clk        (clk),
        .rst_n      (rst_n),
        .in_bundle  (mem_wb_in),
        .out_bundle (mem_wb)
    );

    //-----------------------------------------------------------
    // WB stage
    //-----------------------------------------------------------
    assign we_a     = mem_wb.valid && mem_wb.ctrl.reg_write_a;
    assign wdata_a  = mem_wb.wb_data_a;
    assign we_b     = mem_wb.valid && mem_wb.ctrl.reg_write_b;
    assign wdata_b  = mem_wb.b_val;
    assign we_c     = mem_wb.valid && mem_wb.ctrl.reg_write_c;
    assign wdata_c  = mem_wb.c_val;
    assign we_flags = mem_wb.valid && mem_wb.ctrl.write_flags;
    assign wflags   = mem_wb.flags;

    assign cpu_halted = mem_wb.valid && mem_wb.ctrl.is_halt;

    //-----------------------------------------------------------
    // Debug outputs
    //-----------------------------------------------------------
    assign dbg_a     = rf_a;
    assign dbg_b     = rf_b;
    assign dbg_c     = rf_c;
    assign dbg_pc    = pc_reg;
    assign dbg_sp    = sp_reg;
    assign dbg_flags = rf_flags;
    assign dbg_we_a         = we_a;
    assign dbg_wdata_a      = wdata_a;
    assign dbg_idex_valid   = id_ex.valid;
    assign dbg_idex_opcode  = id_ex.opcode;
    assign dbg_exmem_valid  = ex_mem.valid;
    assign dbg_exmem_opcode = ex_mem.opcode;
    assign dbg_memwb_valid  = mem_wb.valid;
    assign dbg_memwb_opcode = mem_wb.opcode;
    assign dbg_dmem_addr    = dmem_addr;
    assign dbg_dmem_wdata   = dmem_wdata;
    assign dbg_dmem_rdata   = dmem_rdata;
    assign dbg_dmem_we      = dmem_we;
    assign dbg_is_call_mem  = is_call_mem;
    assign dbg_is_ret_mem   = is_ret_mem;
    assign dbg_branch_taken_id = branch_taken_id;
    assign dbg_ret_taken_mem   = ret_taken_mem;
    assign dbg_stall_pc        = stall_pc;
    assign dbg_bubble_id_ex    = bubble_id_ex;
    assign dbg_flush_if_id     = flush_if_id;
    assign dbg_flush_id_ex     = flush_id_ex;
    assign dbg_id_opcode       = id_opcode;
    assign dbg_vaddr        = vaddr;
    assign dbg_paddr        = paddr;
    assign dbg_mmu_fault    = mmu_fault;
    assign dbg_tlb_we       = tlbwr_we;
    assign dbg_mmu_busy     = mmu_busy;
    assign dbg_dcache_hit   = dcache_hit;
    assign dbg_dcache_busy  = dcache_busy;
    assign dbg_mem_stall    = mem_stall;

endmodule : cpu_top
