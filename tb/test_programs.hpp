// test_programs.hpp
// Directed test suite. Each program is a vector<uint32_t> of
// instructions (opcode<<16 | operand16). Every opcode gets at least
// one dedicated test; branch/CALL/RET/hazard/cache/MMU paths get
// scenario tests targeting specific pipeline behavior, not just ISA
// semantics.

#pragma once
#include <cstdint>
#include <string>
#include <vector>

struct TestCase {
    std::string name;
    std::vector<uint32_t> program;
    std::string note;
};

inline uint32_t I(uint8_t opcode, uint16_t operand = 0) {
    return (static_cast<uint32_t>(opcode) << 16) | operand;
}

// Opcodes, mirrored from cpu_pkg.sv
enum : uint8_t {
    OP_NOP = 0x00, OP_LOAD = 0x01, OP_STORE = 0x02, OP_MOVB = 0x03,
    OP_MOVC = 0x04, OP_ADD = 0x05, OP_SUB = 0x06, OP_AND = 0x07,
    OP_OR = 0x08, OP_XOR = 0x09, OP_NOT = 0x0A, OP_INC = 0x0B,
    OP_DEC = 0x0C, OP_CMP = 0x0D, OP_JMP = 0x0E, OP_JZ = 0x0F,
    OP_JNZ = 0x10, OP_CALL = 0x11, OP_RET = 0x12, OP_PUSH = 0x13,
    OP_POP = 0x14, OP_TLBWR = 0x15, OP_HALT = 0xFF
};

// TLBWR operand packs {valid, vpn}; B supplies the PPN. Helper to
// keep test programs readable.
inline uint16_t tlbwr_operand(uint8_t vpn, bool valid) {
    return (static_cast<uint16_t>(valid ? 1 : 0) << 8) | vpn;
}

inline std::vector<TestCase> build_test_suite() {
    std::vector<TestCase> t;

    t.push_back({"movb_movc", {
        I(OP_MOVB, 0x37), I(OP_MOVC, 0x59), I(OP_HALT)
    }, "B/C immediate load, no ALU involved"});

    t.push_back({"add_basic", {
        I(OP_MOVB, 10), I(OP_ADD), I(OP_HALT)
    }, "A=0+10, no carry"});

    t.push_back({"add_carry", {
        I(OP_MOVB, 200), I(OP_ADD), I(OP_MOVB, 100), I(OP_ADD), I(OP_HALT)
    }, "200+100=300 wraps to 44, C=1 - exercises carry-out bit"});

    t.push_back({"sub_no_borrow", {
        I(OP_MOVB, 5), I(OP_ADD), I(OP_MOVB, 3), I(OP_SUB), I(OP_HALT)
    }, "5-3=2, C=0"});

    t.push_back({"sub_borrow", {
        I(OP_MOVB, 3), I(OP_ADD), I(OP_MOVB, 5), I(OP_SUB), I(OP_HALT)
    }, "3-5 underflows to 254, C=1 - exercises the borrow path"});

    t.push_back({"and_op", {
        I(OP_MOVB, 0x3C), I(OP_ADD), I(OP_MOVB, 0x0F), I(OP_AND), I(OP_HALT)
    }, "0x3C & 0x0F = 0x0C"});

    t.push_back({"or_op", {
        I(OP_MOVB, 0x30), I(OP_ADD), I(OP_MOVB, 0x0C), I(OP_OR), I(OP_HALT)
    }, "0x30 | 0x0C = 0x3C"});

    t.push_back({"xor_op", {
        I(OP_MOVB, 0xFF), I(OP_ADD), I(OP_MOVB, 0x0F), I(OP_XOR), I(OP_HALT)
    }, "0xFF ^ 0x0F = 0xF0"});

    t.push_back({"not_op", {
        I(OP_MOVB, 0x0F), I(OP_ADD), I(OP_NOT), I(OP_HALT)
    }, "~0x0F = 0xF0"});

    t.push_back({"inc_basic", {
        I(OP_MOVB, 9), I(OP_ADD), I(OP_INC), I(OP_HALT)
    }, "9+1=10"});

    t.push_back({"inc_overflow", {
        I(OP_MOVB, 255), I(OP_ADD), I(OP_INC), I(OP_HALT)
    }, "255+1 wraps to 0, Z=1 C=1"});

    t.push_back({"dec_basic", {
        I(OP_MOVB, 9), I(OP_ADD), I(OP_DEC), I(OP_HALT)
    }, "9-1=8"});

    t.push_back({"dec_underflow", {
        I(OP_DEC), I(OP_HALT)
    }, "0-1 wraps to 255, C=1 N=1 - A starts at reset value 0"});

    t.push_back({"cmp_equal", {
        I(OP_MOVB, 7), I(OP_ADD), I(OP_MOVB, 7), I(OP_CMP), I(OP_HALT)
    }, "A unchanged by CMP; Z=1 since 7-7=0"});

    t.push_back({"cmp_not_equal", {
        I(OP_MOVB, 7), I(OP_ADD), I(OP_MOVB, 3), I(OP_CMP), I(OP_HALT)
    }, "A unchanged; Z=0 since 7-3=4"});

    t.push_back({"jmp_unconditional", {
        I(OP_JMP, 2), I(OP_MOVC, 0xAA), I(OP_MOVC, 0x55), I(OP_HALT)
    }, "skips index 1 (0xAA) entirely, lands on 0x55"});

    t.push_back({"jz_taken", {
        I(OP_MOVB, 5), I(OP_ADD), I(OP_MOVB, 5), I(OP_CMP),
        I(OP_JZ, 6), I(OP_MOVC, 0xAA), I(OP_HALT)
    }, "Z=1 -> jump taken -> C stays 0 (index 5 skipped)"});

    t.push_back({"jz_not_taken", {
        I(OP_MOVB, 5), I(OP_ADD), I(OP_MOVB, 3), I(OP_CMP),
        I(OP_JZ, 6), I(OP_MOVC, 0xAA), I(OP_HALT)
    }, "Z=0 -> jump not taken -> index 5 executes -> C=0xAA"});

    t.push_back({"jnz_taken", {
        I(OP_MOVB, 5), I(OP_ADD), I(OP_MOVB, 3), I(OP_CMP),
        I(OP_JNZ, 6), I(OP_MOVC, 0xAA), I(OP_HALT)
    }, "Z=0 -> jump taken -> C stays 0"});

    t.push_back({"jnz_not_taken", {
        I(OP_MOVB, 5), I(OP_ADD), I(OP_MOVB, 5), I(OP_CMP),
        I(OP_JNZ, 6), I(OP_MOVC, 0xAA), I(OP_HALT)
    }, "Z=1 -> jump not taken -> C=0xAA"});

    t.push_back({"call_ret_simple", {
        I(OP_JMP, 3), I(OP_MOVC, 0x99), I(OP_RET), I(OP_CALL, 1), I(OP_HALT)
    }, "subroutine sets C=0x99 then returns; SP must end back at 0xFFFF; now a 2-byte return address round-trip"});

    t.push_back({"call_ret_nested", {
        /*0*/ I(OP_JMP, 5),
        /*1*/ I(OP_MOVB, 0x11),
        /*2*/ I(OP_CALL, 7),
        /*3*/ I(OP_RET),
        /*4*/ I(OP_NOP),
        /*5*/ I(OP_CALL, 1),
        /*6*/ I(OP_HALT),
        /*7*/ I(OP_MOVC, 0x77),
        /*8*/ I(OP_RET)
    }, "outer call sets B, inner call sets C; SP must unwind by 4 (2 CALLs x 2 bytes each)"});

    t.push_back({"push_pop", {
        I(OP_MOVB, 0x66), I(OP_ADD), I(OP_PUSH), I(OP_DEC), I(OP_POP), I(OP_HALT)
    }, "push 0x66, corrupt A with DEC, pop restores 0x66; SP returns to 0xFFFF (PUSH/POP still move 1 byte - only A, not a 2-byte address)"});

    t.push_back({"load_store_roundtrip", {
        I(OP_MOVB, 0x2A), I(OP_ADD), I(OP_STORE, 0x50),
        I(OP_DEC), I(OP_LOAD, 0x50), I(OP_HALT)
    }, "store A, corrupt it, load it back"});

    t.push_back({"load_store_wide_address", {
        I(OP_MOVB, 0x2A), I(OP_ADD), I(OP_STORE, 0x1234),
        I(OP_DEC), I(OP_LOAD, 0x1234), I(OP_HALT)
    }, "same as above but at a genuinely large 16-bit address - proves addressing actually widened, not just the operand field"});

    t.push_back({"illegal_opcode", {
        I(0x20, 0xAB), I(OP_HALT)
    }, "undefined opcode must decode as a safe no-op (control_unit default case), not crash"});

    t.push_back({"raw_hazard_chain", {
        I(OP_MOVB, 1), I(OP_ADD), I(OP_INC), I(OP_INC), I(OP_DEC), I(OP_HALT)
    }, "every instruction depends on the immediately preceding one - maximizes RAW-stall path activity"});

    t.push_back({"flags_hazard_chain", {
        I(OP_MOVB, 4), I(OP_ADD), I(OP_MOVB, 4), I(OP_CMP),
        I(OP_JZ, 6), I(OP_MOVC, 0xDD), I(OP_HALT)
    }, "JZ immediately follows the CMP that sets the flag it reads - forces the flags-hazard stall path specifically"});

    // --- Cache-specific: 2-way associativity and eviction at the new scale ---
    // CACHE_LINE_BYTES=8, CACHE_NUM_SETS=16 -> a set repeats every
    // 128 bytes. 0x0000 and 0x0080 share a set with different tags.
    t.push_back({"cache_two_way_no_thrash", {
        I(OP_MOVB, 11), I(OP_ADD), I(OP_STORE, 0x0000),      // way0 of the set
        I(OP_MOVB, 22), I(OP_ADD), I(OP_STORE, 0x0080),      // way1 of the SAME set - must NOT evict way0
        I(OP_DEC),
        I(OP_LOAD, 0x0000),                                    // must still HIT (11) - 2-way means no thrash
        I(OP_HALT)
    }, "two addresses sharing a cache set, 2 ways available - both should stay resident, no eviction"});

    t.push_back({"cache_eviction_writeback_lru", {
        I(OP_MOVB, 11), I(OP_ADD), I(OP_STORE, 0x0000),      // way0
        I(OP_MOVB, 22), I(OP_ADD), I(OP_STORE, 0x0080),      // way1
        I(OP_MOVB, 33), I(OP_ADD), I(OP_STORE, 0x0100),      // THIRD address, same set - now forces an
                                                                 // LRU eviction (way0, since it was accessed
                                                                 // first / least recently)
        I(OP_DEC),
        I(OP_LOAD, 0x0000),                                    // must MISS again, but correctly return 11
                                                                 // via write-back, not stale/zero data
        I(OP_HALT)
    }, "a third address in a full 2-way set forces a real LRU eviction with write-back"});

    // --- MMU-specific: wide-scale remap, fault, and TLB eviction ---
    t.push_back({"mmu_remap_wide", {
        I(OP_MOVB, 5), I(OP_TLBWR, tlbwr_operand(0, true)),     // page 0 -> ppn 5
        I(OP_MOVB, 0x2A), I(OP_ADD), I(OP_STORE, 0x0005),        // virtual page 0, offset 5
        I(OP_DEC),
        I(OP_LOAD, 0x0005),
        I(OP_HALT)
    }, "TLBWR remap at the new 256-page scale, round-tripped through the walker + cache"});

    t.push_back({"mmu_fault_on_invalid_page", {
        I(OP_MOVB, 0), I(OP_TLBWR, tlbwr_operand(3, false)),   // invalidate page 3
        I(OP_LOAD, 0x0300),                                      // page 3 - must fault
        I(OP_MOVC, 0x99),                                        // must NEVER execute
        I(OP_HALT)
    }, "accessing an explicitly-invalidated page must fault and halt before the next instruction runs"});

    t.push_back({"mmu_tlb_eviction_pressure", {
        // Touch 10 distinct pages (TLB has only 8 entries) to force
        // TLB replacement, then re-touch the FIRST one - it should
        // have been evicted from the TLB, forcing a fresh walk, but
        // still translate correctly via the page table (identity
        // mapping default - never remapped in this test).
        I(OP_MOVB, 1), I(OP_ADD), I(OP_STORE, 0x0000),
        I(OP_STORE, 0x0100), I(OP_STORE, 0x0200), I(OP_STORE, 0x0300),
        I(OP_STORE, 0x0400), I(OP_STORE, 0x0500), I(OP_STORE, 0x0600),
        I(OP_STORE, 0x0700), I(OP_STORE, 0x0800), I(OP_STORE, 0x0900),
        I(OP_DEC),
        I(OP_LOAD, 0x0000),   // page 0 - almost certainly evicted from the 8-entry TLB by now
        I(OP_HALT)
    }, "10 distinct pages touched (TLB holds 8) - the TLB must correctly re-walk on eviction, not just on first-ever access"});

    return t;
}
