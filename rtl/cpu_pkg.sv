//=============================================================
// cpu_pkg.sv
// Shared types/constants for the pipelined 8-bit-datapath CPU.
//
// v2 note: the address space was widened from 8 bits (256 bytes -
// too small for a real MMU/cache to mean anything) to 16 bits
// (64KB). That forced the instruction word to widen too (an 8-bit
// operand can't hold a 16-bit address) - see OPERAND_WIDTH below.
// Data registers (A/B/C) stay 8 bits; only ADDRESSING widened.
//=============================================================
package cpu_pkg;

    parameter int DATA_WIDTH    = 8;
    parameter int ADDR_WIDTH    = 16;
    parameter int OPERAND_WIDTH = 16;               // operand field width - must be >= ADDR_WIDTH
    parameter int INSTR_WIDTH   = 8 + OPERAND_WIDTH; // opcode(8) + operand(16) = 24 bits
    parameter int IMEM_DEPTH    = 65536;
    parameter int DMEM_DEPTH    = 65536;

    //---------------------------------------------------------
    // MMU parameters - a genuine two-level translation now:
    //   TLB (small, fast, associative) backed by a page table
    //   (one entry per virtual page, held in physical memory,
    //   walked by hardware on a TLB miss).
    //
    // 256-byte pages (8-bit offset), 256 possible virtual pages
    // (8-bit VPN) -> a 64KB address space with a realistic
    // page-to-frame ratio. Critically, the TLB (8 entries) now
    // holds far FEWER entries than there are pages (256) - unlike
    // the v1 design, this TLB has to actually replace entries and
    // can genuinely miss on a validly-mapped page (not just an
    // unmapped one) - see mmu.sv and CACHE_MMU.md for the walker.
    //---------------------------------------------------------
    parameter int VPN_WIDTH    = 8;
    parameter int OFFSET_WIDTH = ADDR_WIDTH - VPN_WIDTH; // 8
    parameter int NUM_PAGES    = 1 << VPN_WIDTH;          // 256 (page table size)
    parameter int TLB_ENTRIES  = 8;                        // fully-associative TLB size
    parameter int TLB_IDX_BITS = $clog2(TLB_ENTRIES);

    //---------------------------------------------------------
    // Data cache parameters - now 2-way set-associative (was
    // direct-mapped in v1), with real per-set LRU replacement.
    // 16-bit physical address = tag + index + block offset.
    // 8 bytes/line x 16 sets x 2 ways = 256 bytes cached.
    //---------------------------------------------------------
    parameter int CACHE_LINE_BYTES  = 8;
    parameter int CACHE_NUM_SETS    = 16;
    parameter int CACHE_WAYS        = 2;
    parameter int CACHE_OFFSET_BITS = $clog2(CACHE_LINE_BYTES); // 3
    parameter int CACHE_INDEX_BITS  = $clog2(CACHE_NUM_SETS);   // 4
    parameter int CACHE_TAG_BITS    = ADDR_WIDTH - CACHE_INDEX_BITS - CACHE_OFFSET_BITS; // 9

    //---------------------------------------------------------
    // Opcodes (top 8 bits of the 24-bit instruction word)
    //---------------------------------------------------------
    typedef enum logic [7:0] {
        OP_NOP   = 8'h00,  // also used as the pipeline bubble
        OP_LOAD  = 8'h01,  // A <- Mem[operand]      (virtual addr, through MMU+cache)
        OP_STORE = 8'h02,  // Mem[operand] <- A       (virtual addr, through MMU+cache)
        OP_MOVB  = 8'h03,  // B <- operand[7:0] (immediate - B is only 8 bits wide)
        OP_MOVC  = 8'h04,  // C <- operand[7:0] (immediate)
        OP_ADD   = 8'h05,  // A <- A + B
        OP_SUB   = 8'h06,  // A <- A - B
        OP_AND   = 8'h07,  // A <- A & B
        OP_OR    = 8'h08,  // A <- A | B
        OP_XOR   = 8'h09,  // A <- A ^ B
        OP_NOT   = 8'h0A,  // A <- ~A
        OP_INC   = 8'h0B,  // A <- A + 1
        OP_DEC   = 8'h0C,  // A <- A - 1
        OP_CMP   = 8'h0D,  // flags <- A - B (no writeback)
        OP_JMP   = 8'h0E,  // PC <- operand
        OP_JZ    = 8'h0F,  // PC <- operand if Z
        OP_JNZ   = 8'h10,  // PC <- operand if !Z
        OP_CALL  = 8'h11,  // push PC+1, PC <- operand   (through MMU+cache)
        OP_RET   = 8'h12,  // pop PC                      (through MMU+cache)
        OP_PUSH  = 8'h13,  // push A                      (through MMU+cache)
        OP_POP   = 8'h14,  // A <- pop                    (through MMU+cache)
        // TLBWR: operand[7:0] = VPN, operand[8] = valid, B[7:0] = PPN.
        // Writes the PAGE TABLE entry for that VPN (not the TLB
        // directly - see mmu.sv). Any TLB entry currently caching
        // that VPN is invalidated in the same cycle, so a remap is
        // never served stale out of the TLB.
        OP_TLBWR = 8'h15,
        OP_HALT  = 8'hFF   // stop
    } opcode_t;

    //---------------------------------------------------------
    // ALU control
    //---------------------------------------------------------
    typedef enum logic [3:0] {
        ALU_ADD, ALU_SUB, ALU_AND, ALU_OR, ALU_XOR,
        ALU_NOT, ALU_INC,  ALU_DEC, ALU_CMP, ALU_PASS
    } alu_op_t;

    //---------------------------------------------------------
    // Branch classification
    //---------------------------------------------------------
    typedef enum logic [2:0] {
        BR_NONE, BR_JMP, BR_JZ, BR_JNZ, BR_CALL, BR_RET
    } branch_t;

    //---------------------------------------------------------
    // Flags
    //---------------------------------------------------------
    typedef struct packed {
        logic z;
        logic c;
        logic n;
    } flags_t;

    //---------------------------------------------------------
    // Control signal bundle produced by the control unit in ID,
    // carried down the pipeline alongside the data.
    //---------------------------------------------------------
    typedef struct packed {
        alu_op_t  alu_op;
        logic     alu_src_imm;   // ALU B operand comes from operand field
        logic     reg_write_a;
        logic     reg_write_b;
        logic     reg_write_c;
        logic     write_flags;
        logic     mem_read;
        logic     mem_write;
        logic     is_branch;
        branch_t  branch_type;
        logic     is_push;
        logic     is_pop;
        logic     is_halt;
        logic     is_tlbwr;
        // Source dependencies - used by the hazard unit to decide
        // whether ID needs to stall for an in-flight write.
        logic     reads_a;
        logic     reads_b;
        logic     reads_flags;
    } ctrl_t;

    function automatic ctrl_t ctrl_bubble();
        ctrl_t c;
        c = '0;
        c.alu_op      = ALU_PASS;
        c.branch_type = BR_NONE;
        return c;
    endfunction

    //---------------------------------------------------------
    // Page table entry (lives in physical memory, one per VPN -
    // ptmem.sv). Software (TLBWR) writes these; hardware (mmu.sv's
    // walker) reads them on a TLB miss.
    //---------------------------------------------------------
    typedef struct packed {
        logic                 valid;
        logic [VPN_WIDTH-1:0] ppn;   // PPN is the same width as VPN: physical and
                                       // virtual address spaces are the same size here.
    } pte_t;

    //---------------------------------------------------------
    // TLB entry: a page-table entry plus the tag (VPN) it was
    // cached under, since the TLB is associative (any entry can
    // hold any VPN's mapping, unlike v1's direct-VPN-indexed table).
    //---------------------------------------------------------
    typedef struct packed {
        logic                 valid;
        logic [VPN_WIDTH-1:0] tag;   // which VPN this entry caches
        logic [VPN_WIDTH-1:0] ppn;
    } tlb_entry_t;

    //---------------------------------------------------------
    // Pipeline register payloads
    //---------------------------------------------------------
    typedef struct packed {
        logic [INSTR_WIDTH-1:0] instr;
        logic [ADDR_WIDTH-1:0]  pc;
        logic                   valid;
    } if_id_t;

    typedef struct packed {
        opcode_t                    opcode;
        logic [OPERAND_WIDTH-1:0]   operand;
        logic [ADDR_WIDTH-1:0]      pc;
        logic [DATA_WIDTH-1:0]      a_val;
        logic [DATA_WIDTH-1:0]      b_val;
        logic [DATA_WIDTH-1:0]      c_val;
        flags_t                     flags;
        ctrl_t                      ctrl;
        logic                       valid;
    } id_ex_t;

    typedef struct packed {
        opcode_t                    opcode;
        logic [OPERAND_WIDTH-1:0]   operand;
        logic [ADDR_WIDTH-1:0]      pc;
        logic [DATA_WIDTH-1:0]      alu_result;  // also used as store data (A passthrough)
        logic [DATA_WIDTH-1:0]      b_val;
        logic [DATA_WIDTH-1:0]      c_val;
        flags_t                     flags;
        flags_t                     flags_new;   // flags computed this cycle by the ALU
        ctrl_t                      ctrl;
        logic                       valid;
    } ex_mem_t;

    typedef struct packed {
        opcode_t                opcode;
        logic [DATA_WIDTH-1:0]  wb_data_a;   // final value to write into A
        logic [DATA_WIDTH-1:0]  b_val;
        logic [DATA_WIDTH-1:0]  c_val;
        flags_t                 flags;
        ctrl_t                  ctrl;
        logic                   valid;
    } mem_wb_t;

    //---------------------------------------------------------
    // Instruction-encoding helper - used by both RTL (nowhere,
    // currently) and every testbench, so test programs are built
    // by calling this rather than hand-packing hex literals. One
    // definition, reused everywhere, instead of every test file
    // repeating (and risking transcribing wrong) the same bit
    // packing.
    //---------------------------------------------------------
    function automatic logic [INSTR_WIDTH-1:0] mk_instr(
        input opcode_t                  op,
        input logic [OPERAND_WIDTH-1:0] operand
    );
        return {op, operand};
    endfunction

endpackage : cpu_pkg
