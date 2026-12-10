# 5-Stage Pipelined CPU with MMU and 2-Way Data Cache (SystemVerilog)

![Language](https://img.shields.io/badge/SystemVerilog-RTL-blue)
![Simulator](https://img.shields.io/badge/Verilator-5.x-green)

A 5-stage pipelined CPU (**IF → ID → EX → MEM → WB**) with an 8-bit accumulator datapath and a deliberately realistic memory system: a 16-bit (64 KB) address space, a 256-page **MMU** with an 8-entry TLB backed by a hardware page-table walker, and a **2-way set-associative write-back data cache** with LRU replacement.

The focus of the project is **verification**: every instruction, hazard class, cache behaviour and MMU behaviour is checked by self-checking testbenches, a golden reference model, SVA assertions and functional coverage. Real bugs found along the way are documented below.

---

## Highlights

- 5-stage in-order pipeline with a dedicated hazard unit (RAW stalls, flag hazards, branch flushes, memory-stall hold)
- 24-bit fixed-width ISA, 23 opcodes (including NOP and HALT), absolute branch addressing
- MMU: 256 virtual pages, 8-entry fully-associative TLB, hardware page-table walker, fault detection, `TLBWR` to remap pages at run time
- Data cache: 2-way set-associative, 16 sets, 8-byte lines (256 B), write-back, per-set LRU
- Hierarchical verification: C++ golden-model scoreboard + native SystemVerilog testbenches + SVA + functional and code coverage
- Open-source flow only: **Verilator** + **GTKWave**

---

## Architecture

Detailed datapath diagram (control, hazard status, MMU and cache included):

![CPU architecture](docs/images/cpu_architecture.svg)

| Stage | Responsibility |
|---|---|
| **IF** | Fetch the 24-bit instruction at `PC` |
| **ID** | Decode (`control_unit`), read registers, resolve `JMP/JZ/JNZ/CALL`, hazard detection |
| **EX** | ALU operation, flag generation (`Z`, `C`, `N`) |
| **MEM** | Only stage that touches data memory: MMU translation → cache lookup → physical memory; stack pointer update; `RET` resolution |
| **WB** | Single commit point for registers and flags |

### Hazard handling

| Hazard | Strategy | Cost |
|---|---|---|
| RAW on `A` / `B` / flags | **Stall** (no forwarding) | Stall until the producer reaches WB |
| `JMP` / `JZ` / `JNZ` / `CALL` | Resolved in **ID** (absolute target = operand) | 1-cycle penalty (flush `if_id`) |
| `RET` | Resolved in **MEM** (target is read from the stack) | 3-cycle penalty (flush `if_id`, `id_ex`, `ex_mem`) |
| Structural: TLB miss and/or cache miss | `mem_stall` **holds** `if_id` / `id_ex` / `ex_mem` | Variable: page-table walk + refill/write-back burst |

`CALL` / `RET` move a 2-byte return address as two separate memory transactions, sequenced by a small byte-index state machine on top of the normal MMU + cache handling.

---

## Instruction Set

24-bit fixed-width word: `[23:16] opcode | [15:0] operand`.
Registers: `A` (accumulator), `B`, `C` (8-bit), `PC`, `SP` (16-bit), flags `{Z, C, N}`.

| Opcode | Mnemonic | Operand | Description |
|---|---|---|---|
| 0x00 | NOP | – | No-op / pipeline bubble |
| 0x01 | LOAD | addr | `A ← Mem[addr]` (virtual address, through MMU + cache) |
| 0x02 | STORE | addr | `Mem[addr] ← A` (virtual address, through MMU + cache) |
| 0x03 | MOVB | imm | `B ← imm[7:0]` |
| 0x04 | MOVC | imm | `C ← imm[7:0]` |
| 0x05 | ADD | – | `A ← A + B` |
| 0x06 | SUB | – | `A ← A - B` |
| 0x07 | AND | – | `A ← A & B` |
| 0x08 | OR | – | `A ← A \| B` |
| 0x09 | XOR | – | `A ← A ^ B` |
| 0x0A | NOT | – | `A ← ~A` |
| 0x0B | INC | – | `A ← A + 1` |
| 0x0C | DEC | – | `A ← A - 1` |
| 0x0D | CMP | – | `flags ← A - B` (no write-back) |
| 0x0E | JMP | addr | `PC ← addr` |
| 0x0F | JZ | addr | `PC ← addr` if `Z` |
| 0x10 | JNZ | addr | `PC ← addr` if `!Z` |
| 0x11 | CALL | addr | Push `PC+1` (2 bytes), `PC ← addr` |
| 0x12 | RET | – | Pop `PC` (2 bytes) |
| 0x13 | PUSH | – | Push `A` |
| 0x14 | POP | – | `A ← pop` |
| 0x15 | TLBWR | – | `operand[7:0]` = VPN, `operand[8]` = valid, `B` = PPN; writes the page table entry |
| 0xFF | HALT | – | Stop |

**Encoding example:** `MOVB 5` → `0x030005`, `JMP 0x0010` → `0x0E0010`, `HALT` → `0xFF0000`.

---

## Memory System

| Parameter | Value |
|---|---|
| Address space | 16-bit (64 KB), instruction word 24-bit |
| Page size / pages | 256 B / 256 virtual pages (8-bit VPN) |
| TLB | 8 entries, fully associative, round-robin replacement |
| Page table | 256 entries (one per VPN), walked by hardware on a TLB miss |
| Reset state | Identity mapping; an invalid page raises a fault and halts the CPU |
| D-cache | 2-way set-associative, 16 sets × 8 B lines = 256 B, write-back, LRU |
| Address split | tag 9 bits / index 4 bits / offset 3 bits |

`TLBWR` writes the **page table** (not the TLB directly) and invalidates any TLB entry caching that VPN in the same cycle, so a remap is never served stale.

---

## Repository Structure

```
.
├── rtl/                  # synthesizable design
│   ├── cpu_pkg.sv        #   opcodes, structs, MMU/cache parameters
│   ├── cpu_top.sv        #   top level: 5 stages, PC/SP, MMU + cache integration
│   ├── alu.sv  regfile.sv  control_unit.sv  hazard_unit.sv
│   ├── if_id_reg.sv  id_ex_reg.sv  ex_mem_reg.sv  mem_wb_reg.sv
│   ├── mmu.sv  ptmem.sv  dcache.sv  dmem.sv  imem.sv
├── tb/                   # verification
│   ├── tb_cpu.cpp  reference_model.hpp  test_programs.hpp   # C++ + golden model
│   ├── tb_common.svh                                        # shared tasks + SVA
│   └── tb_alu.sv  tb_branches.sv  tb_callret.sv  tb_hazards.sv
│       tb_cache.sv  tb_mmu.sv  tb_coverage.sv
├── programs/             # program.hex and example programs
├── Makefile
├──README.md

```

---

### Running your own program

Programs are plain hex, one 24-bit instruction per line (`$readmemh`), loaded from `programs/program.hex` at time 0. Testbenches instead use a backdoor load port on `imem`, so each test can load a different program without recompiling.

---

## Verification

### Strategy

1. **Golden-model scoreboard**: `reference_model.hpp` is an independent software model of the ISA, including page-table translation and 2-byte `CALL`/`RET`. Each directed program runs on the RTL and the model; final architectural state (`A`, `B`, `C`, flags, `SP`, memory, halt/fault status) must match.
2. **Directed tests**: every opcode has at least one dedicated test; scenario tests target specific pipeline behaviour (taken / not-taken branches, nested `CALL`/`RET`, RAW chains, flag hazards, illegal opcode, cache eviction, TLB pressure).
3. **Behavioural checks, not just final values**: `tb_cache.sv` and `tb_mmu.sv` watch `dbg_dcache_hit`, `dbg_dcache_busy`, `dbg_dmem_we`, `dbg_vaddr`, `dbg_paddr` directly, because a cache or MMU can return the right value while being wrong about *how* it got there (hit/miss classification, miss timing, whether a write-back really happened).
4. **SVA regression guards** (active in every SV testbench): halt opcode consistency, stall/bubble consistency, and `ASSERT_NO_BRANCH_WHILE_STALLED`, which encodes the invariant broken by bug #2 below.
5. **Functional coverage**: `tb_coverage.sv` checks that every opcode, both outcomes of each conditional branch, every hazard/flush condition, and cache/MMU events are exercised.

### Test suites

| Suite | Focus |
|---|---|
| `tb_cpu.cpp` | 33 directed programs scoreboarded against the golden model |
| `tb_alu.sv` | Every ALU op, carry/borrow/zero/negative flag edge cases |
| `tb_branches.sv` | `JMP`, `JZ`/`JNZ` taken and not-taken |
| `tb_callret.sv` | `CALL`/`RET` (simple and nested), `PUSH`/`POP`, load/store round trip |
| `tb_hazards.sv` | RAW and flag-hazard stalls, illegal-opcode fail-safe |
| `tb_cache.sv` | Hit/miss timing, 2-way no-thrash, dirty eviction + write-back + LRU |
| `tb_mmu.sv` | Identity default, remap, page fault, TLB eviction pressure, `TLBWR` bypasses cache |
| `tb_coverage.sv` | Functional coverage across a representative mix |

### Results

```text

$ make lint
<verilator --lint-only -Wall -Irtl rtl/cpu_pkg.sv rtl/alu.sv rtl/regfile.sv rtl/control_unit.sv rtl/hazard_unit.sv rtl/imem.sv rtl/dmem.sv rtl/ptmem.sv rtl/mmu.sv rtl/dcache.sv rtl/if_id_reg.sv rtl/id_ex_reg.sv rtl/ex_mem_reg.sv rtl/mem_wb_reg.sv rtl/cpu_top.sv
- V e r i l a t i o n   R e p o r t: Verilator 5.032 2025-01-01 rev (Debian 5.032-1)
- Verilator: Built from 0.448 MB sources in 16 modules, into 0.147 MB in 5 C++ files needing 0.000 MB
- Verilator: Walltime 0.596 s (elab=0.010, cvt=0.043, bld=0.000); cpu 0.097 s on 1 threads; alloced 10.656 MB>

$ make run
<
movb_movc                   PASS
add_basic                   PASS
add_carry                   PASS
sub_no_borrow               PASS
sub_borrow                  PASS
and_op                      PASS
or_op                       PASS
xor_op                      PASS
not_op                      PASS
inc_basic                   PASS
inc_overflow                PASS
dec_basic                   PASS
dec_underflow               PASS
cmp_equal                   PASS
cmp_not_equal               PASS
jmp_unconditional           PASS
jz_taken                    PASS
jz_not_taken                PASS
jnz_taken                   PASS
jnz_not_taken               PASS
call_ret_simple             PASS
call_ret_nested             PASS
push_pop                    PASS
load_store_roundtrip        PASS
load_store_wide_address     PASS
illegal_opcode              PASS
raw_hazard_chain            PASS
flags_hazard_chain          PASS
cache_two_way_no_thrash     PASS
cache_eviction_writeback_lruPASS
mmu_remap_wide              PASS
mmu_fault_on_invalid_page   PASS
mmu_tlb_eviction_pressure   PASS

33/33 tests passed.>

$ make sv
<
./obj_dir/sv_alu
movb_movc                PASS
add_basic                PASS
add_carry                PASS
sub_no_borrow            PASS
sub_borrow               PASS
and_op                   PASS
or_op                    PASS
xor_op                   PASS
not_op                   PASS
inc_basic                PASS
inc_overflow             PASS
dec_basic                PASS
dec_underflow            PASS
cmp_equal                PASS
cmp_not_equal            PASS

[tb_alu] 15/15 tests passed.

./obj_dir/sv_branches
jmp_unconditional        PASS
jz_taken                 PASS
jz_not_taken             PASS
jnz_taken                PASS
jnz_not_taken            PASS

[tb_branches] 5/5 tests passed.

./obj_dir/sv_callret
call_ret_simple          PASS
call_ret_nested          PASS
push_pop                 PASS
load_store_roundtrip     PASS
load_store_wide_address  PASS

[tb_callret] 5/5 tests passed.

./obj_dir/sv_hazards
illegal_opcode           PASS
raw_hazard_chain         PASS
flags_hazard_chain       PASS

[tb_hazards] 3/3 tests passed.

./obj_dir/sv_cache
cache_roundtrip_value    PASS
cache_cold_miss_happens      PASS
cache_two_way_no_thrash  PASS
cache_eviction_writeback_lru PASS
cache_eviction_did_writeback PASS

[tb_cache] 5/5 tests passed.

./obj_dir/sv_mmu
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_identity_default         PASS
mmu_remap_roundtrip          PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_remap_translation        PASS
mmu_fault_halts_cpu          PASS
tlbwr_bypasses_cache         PASS
mmu_tlb_eviction_pressure PASS

[tb_mmu] 26/26 tests passed.
>
```

**Functional coverage** (`make sv-coverage`):

```text
-- Functional coverage (across every program below) ---
  (raw passthrough of undefined opcode 0x20 also observed)
opcode bins hit          : 23 / 23
JZ  taken/not-taken       : both seen: YES
JNZ taken/not-taken       : both seen: YES
RAW/mem stall fired       : YES (563 cycles)
1-cycle flush (if_id)     : YES (73 cycles)
3-cycle flush (id_ex)     : YES (51 cycles)
CALL stack push fired     : YES (25 cycles)
RET stack pop fired       : YES (103 cycles)
Cache miss (mem_stall)    : YES (132 cycles)
Cache hit vs miss seen    : hits=7 misses=13 (both seen: YES)
TLBWR executed            : YES (3 cycles)
MMU fault triggered       : YES (1 cycles)
```

**Code coverage** (`make cov`): <!-- TODO: paste final line/toggle % -->. Raw Verilator line/toggle numbers understate real coverage here: many "uncovered" points are port/declaration lines, toggle bits on wide debug buses, and at least one confirmed tool-attribution artifact (e.g. `ALU_OR` reported zero-hit although `or_op` passes and was traced cycle by cycle). Functional coverage above is the more meaningful metric.


### Bugs found by this verification flow

| # | Bug | How it was caught | Fix |
|---|---|---|---|
| 1 | Hazard unit only checked `id_ex` and `ex_mem` for pending writes; a producer sitting in `mem_wb` writes the register file on the same edge ID reads it, so ID saw the old value | Directed ALU / RAW-chain tests | Added `mem_wb` to the RAW check for `A`, `B` and flags |
| 2 | `JNZ` decided on stale flags while a RAW stall was active (`jnz_not_taken` failed, other branch tests passed) | Directed test vs. golden model | Gate `branch_taken_id` with the hazard unit's stall; added `ASSERT_NO_BRANCH_WHILE_STALLED` |
| 3 | ID-resolved branch flushed `id_ex` in the same cycle it was being latched there, so `CALL` replaced itself with a bubble and its stack push never happened | Call/return tests | Flush only the stage holding the wrong-path instruction (`if_id`) |
| 4 | Cache refill returned the wrong byte when the requested offset was not the last byte fetched | Dirty-eviction test (first case where the two differed) | Fixed read-bypass in `dcache.sv` |
| 5 | Testbench-side one-cycle skew: coverage counter compared `ID/EX` opcode with an `ID`-stage branch signal and reported 0 taken branches | Coverage output disagreed with passing regression | Added a same-stage tap `dbg_id_opcode` |

Note: Verilator 5.020 does not support SystemVerilog `covergroup`, so `tb_coverage.sv` implements the same coverage questions with plain counter bins.

---

## Debug Ports on `cpu_top`

Architectural state, per-stage valid/opcode, and hazard/flush signals, plus: `dbg_vaddr`, `dbg_paddr`, `dbg_mmu_fault`, `dbg_mmu_busy`, `dbg_tlb_we`, `dbg_dcache_hit`, `dbg_dcache_busy`, `dbg_mem_stall`, `cpu_faulted`.

---

## Known Limitations and Future Work

- No forwarding: RAW hazards are resolved by stalling (accumulator ISA is hazard-heavy by design)
- No branch prediction (static fetch-through with flush on taken)
- Data-side MMU/cache only; instruction fetch is untranslated and uncached
- `imem` is a simulation-style memory with a backdoor load port
- Page faults halt the CPU rather than raising a trap

Natural next steps: EX/MEM and MEM/WB forwarding, a simple branch predictor, instruction-side MMU/cache, constrained-random testing against the reference model.

---
