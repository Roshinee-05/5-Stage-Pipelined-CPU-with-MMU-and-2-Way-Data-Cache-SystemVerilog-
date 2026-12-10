// reference_model.hpp
//
// A pure-software "golden" implementation of the ISA, used as a
// scoreboard: run the same program through this model and through
// the RTL, then compare final architectural state. This model is
// intentionally NOT pipelined and NOT cycle-accurate - it only
// needs to get the *final* answer right, since that's what the
// hazard/flush logic in the RTL is trying to preserve despite the
// pipelining underneath.
//
// MMU note: this model translates addresses directly against the
// PAGE TABLE, not a simulated TLB. That's a deliberate and correct
// simplification, not a missing feature - a TLB is only a cache of
// the page table, and the RTL's TLBWR invalidates any stale cached
// TLB entry the moment the page table changes (see mmu.sv), so the
// two are architecturally guaranteed to agree at every instruction
// boundary. Modeling a fake associative TLB here would add
// complexity with no effect on what this scoreboard can check.
//
// Semantics here must match alu.sv/mmu.sv/cpu_top.sv bit-for-bit
// (same flag computation, same page table layout, same stack
// convention) or this stops being a useful scoreboard.

#pragma once
#include <cstdint>
#include <vector>
#include <cstring>

struct RefFlags {
    bool z = false, c = false, n = false;
    bool operator==(const RefFlags& o) const {
        return z == o.z && c == o.c && n == o.n;
    }
};

class ReferenceModel {
public:
    uint8_t  A = 0, B = 0, C = 0;
    uint16_t PC = 0;
    uint16_t SP = 0xFFFF;      // matches sp_reg reset value in cpu_top.sv
    RefFlags flags;
    bool     halted = false;
    bool     faulted = false;
    int      steps_taken = 0;

    ReferenceModel() {
        std::memset(dmem, 0, sizeof(dmem));
        // Identity-mapped page table by default - matches ptmem.sv's
        // reset state, so a program that never issues TLBWR sees no
        // behavioral difference from having no MMU at all.
        for (int i = 0; i < 256; i++) {
            page_table_valid[i] = true;
            page_table_ppn[i]   = (uint8_t)i;
        }
    }

    void load_program(const std::vector<uint32_t>& prog) {
        for (size_t i = 0; i < prog.size() && i < 65536; i++) imem_[i] = prog[i];
        for (size_t i = prog.size(); i < 65536 && i < prog.size() + 64; i++) imem_[i] = 0;
        // (Only clearing a small tail, not the whole 64K, purely for
        // simulation speed in this reference model - any address the
        // program doesn't reach is never read anyway.)
    }

    // Run until HALT retires, a fault halts execution, or a safety
    // step limit is hit. Returns false if it timed out (a runaway
    // program - either a real bug or a badly-written test).
    bool run(int max_steps = 5000) {
        while (!halted && !faulted && steps_taken < max_steps) {
            step();
            steps_taken++;
        }
        return halted || faulted;
    }

private:
    uint32_t imem_[65536] = {0};
    uint8_t  dmem[65536];
    bool     page_table_valid[256];
    uint8_t  page_table_ppn[256];

    // Reproduces alu.sv exactly: 9-bit wide result, C = bit 8.
    void alu_op(int op, uint8_t a, uint8_t b, uint8_t& result, RefFlags& f) {
        int wide = 0;
        switch (op) {
            case 0: wide = a + b; break;             // ALU_ADD
            case 1: wide = (a - b) & 0x1FF; break;    // ALU_SUB
            case 2: wide = a & b; break;              // ALU_AND
            case 3: wide = a | b; break;              // ALU_OR
            case 4: wide = a ^ b; break;               // ALU_XOR
            case 5: wide = (~a) & 0xFF; break;         // ALU_NOT
            case 6: wide = a + 1; break;                // ALU_INC
            case 7: wide = (a - 1) & 0x1FF; break;      // ALU_DEC
            case 8: wide = (a - b) & 0x1FF; break;      // ALU_CMP (flags only)
            default: wide = a; break;                    // ALU_PASS
        }
        result = wide & 0xFF;
        f.z = (result == 0);
        f.c = (wide >> 8) & 1;
        f.n = (result >> 7) & 1;
    }

    // Returns true and sets paddr on success; returns false (and
    // sets `faulted`) on an access to an invalid page - matching
    // the RTL's halt-on-fault simplification (see CACHE_MMU.md).
    bool translate(uint16_t vaddr, uint16_t& paddr) {
        uint8_t vpn    = (vaddr >> 8) & 0xFF;
        uint8_t offset = vaddr & 0xFF;
        if (!page_table_valid[vpn]) {
            faulted = true;
            return false;
        }
        paddr = ((uint16_t)page_table_ppn[vpn] << 8) | offset;
        return true;
    }

    void step() {
        uint32_t instr   = imem_[PC];
        uint8_t  opcode  = (instr >> 16) & 0xFF;
        uint16_t operand = instr & 0xFFFF;
        uint16_t next_pc = PC + 1;
        uint8_t  result;
        RefFlags newf;
        uint16_t paddr;

        switch (opcode) {
            case 0x00: break; // NOP
            case 0x01:  // LOAD
                if (!translate(operand, paddr)) return;
                A = dmem[paddr];
                break;
            case 0x02:  // STORE
                if (!translate(operand, paddr)) return;
                dmem[paddr] = A;
                break;
            case 0x03: B = operand & 0xFF; break;   // MOVB (low 8 bits only - B is 8-bit)
            case 0x04: C = operand & 0xFF; break;   // MOVC
            case 0x05: alu_op(0, A, B, result, newf); A = result; flags = newf; break; // ADD
            case 0x06: alu_op(1, A, B, result, newf); A = result; flags = newf; break; // SUB
            case 0x07: alu_op(2, A, B, result, newf); A = result; flags = newf; break; // AND
            case 0x08: alu_op(3, A, B, result, newf); A = result; flags = newf; break; // OR
            case 0x09: alu_op(4, A, B, result, newf); A = result; flags = newf; break; // XOR
            case 0x0A: alu_op(5, A, B, result, newf); A = result; flags = newf; break; // NOT
            case 0x0B: alu_op(6, A, B, result, newf); A = result; flags = newf; break; // INC
            case 0x0C: alu_op(7, A, B, result, newf); A = result; flags = newf; break; // DEC
            case 0x0D: alu_op(8, A, B, result, newf); flags = newf; break;             // CMP

            case 0x0E: next_pc = operand; break;                        // JMP
            case 0x0F: if (flags.z)  next_pc = operand; break;          // JZ
            case 0x10: if (!flags.z) next_pc = operand; break;          // JNZ

            case 0x11: {                                                 // CALL
                uint16_t ret = PC + 1;
                uint16_t p_low, p_high;
                if (!translate(SP, p_low)) return;
                dmem[p_low] = ret & 0xFF;                 // low byte at SP
                if (!translate((uint16_t)(SP - 1), p_high)) return;
                dmem[p_high] = (ret >> 8) & 0xFF;          // high byte at SP-1
                SP = SP - 2;
                next_pc = operand;
                break;
            }
            case 0x12: {                                                 // RET
                uint16_t p_high, p_low;
                if (!translate((uint16_t)(SP + 1), p_high)) return;
                uint8_t high = dmem[p_high];
                if (!translate((uint16_t)(SP + 2), p_low)) return;
                uint8_t low = dmem[p_low];
                SP = SP + 2;
                next_pc = ((uint16_t)high << 8) | low;
                break;
            }
            case 0x13:                                                   // PUSH
                if (!translate(SP, paddr)) return;
                dmem[paddr] = A;
                SP = SP - 1;
                break;
            case 0x14:                                                   // POP
                if (!translate((uint16_t)(SP + 1), paddr)) return;
                A = dmem[paddr];
                SP = SP + 1;
                break;

            case 0x15: {                                                  // TLBWR
                uint8_t vpn   = operand & 0xFF;
                bool    valid = (operand >> 8) & 0x1;
                page_table_valid[vpn] = valid;
                page_table_ppn[vpn]   = B;  // PPN comes from B (full 8 bits)
                break;
            }

            case 0xFF: halted = true; break;                             // HALT

            default: break; // illegal opcode -> treated as NOP, matches control_unit's default
        }

        if (!halted && !faulted) PC = next_pc;
    }
};
