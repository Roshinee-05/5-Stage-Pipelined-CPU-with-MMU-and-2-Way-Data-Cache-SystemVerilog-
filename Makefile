# Build/run the pipelined CPU (+ MMU + 2-way data cache) with Verilator.
#
# v2 scale: 16-bit address space (64KB), 24-bit instructions (8-bit
# opcode + 16-bit operand), 256-page MMU with an 8-entry associative
# TLB backed by a real page table + hardware walker, 2-way set-
# associative write-back cache. See CACHE_MMU.md for the full story.
#
# RTL:
#   tb/tb_cpu.cpp - C++/Verilator harness, scoreboards against a
#                   software reference model (tb/reference_model.hpp).
#
#   tb/tb_*.sv    - native SystemVerilog, split by topic (ALU,
#                   branches, CALL/RET, hazards, cache, MMU) instead
#                   of one combined file - each is self-contained,
#                   independently runnable, uses the SAME
#                   check_result(...) self-checking format, and
#                   produces a waveform.vcd viewable in GTKWave (see
#                   TESTING.md for which signals are worth adding
#                   first, per suite).
#
# Every test program is built with cpu_pkg::mk_instr(opcode, operand)
# rather than hand-packed hex, to avoid transcription errors at the
# 24-bit instruction width.

RTL = rtl/cpu_pkg.sv rtl/alu.sv rtl/regfile.sv rtl/control_unit.sv \
      rtl/hazard_unit.sv rtl/imem.sv rtl/dmem.sv rtl/ptmem.sv rtl/mmu.sv \
      rtl/dcache.sv rtl/if_id_reg.sv rtl/id_ex_reg.sv rtl/ex_mem_reg.sv \
      rtl/mem_wb_reg.sv rtl/cpu_top.sv

# NOTE: cpu_pkg.sv must come first - Verilator compiles files in the
# order given, and every other file imports the package.

.PHONY: lint build run wave cov sv sv-alu sv-branches sv-callret sv-hazards sv-cache sv-mmu sv-coverage clean

lint:
	verilator --lint-only -Wall -Irtl $(RTL)

build:
	verilator --cc --exe --build --trace -Irtl -Itb $(RTL) tb/tb_cpu.cpp -o cpu_sim --top-module cpu_top

run: build
	./obj_dir/cpu_sim

wave: run
	gtkwave waveform.vcd

# Coverage build (C++ harness): line + toggle coverage.
cov:
	verilator --cc --exe --build --trace --coverage --coverage-line --coverage-toggle \
	    -Irtl -Itb $(RTL) tb/tb_cpu.cpp -o cpu_test_cov --top-module cpu_top
	./obj_dir/cpu_test_cov
	verilator_coverage --annotate cov_annotated coverage.dat

# --- Split native SystemVerilog testbenches ---------------------
# Each builds with --trace and copies its waveform to a suite-
# specific filename afterward, so multiple suites' waveforms can
# coexist instead of overwriting one shared waveform.vcd.

sv-alu:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_alu.sv --top-module tb_alu -o sv_alu
	./obj_dir/sv_alu
	cp waveform.vcd tb_alu_waveform.vcd

sv-branches:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_branches.sv --top-module tb_branches -o sv_branches
	./obj_dir/sv_branches
	cp waveform.vcd tb_branches_waveform.vcd

sv-callret:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_callret.sv --top-module tb_callret -o sv_callret
	./obj_dir/sv_callret
	cp waveform.vcd tb_callret_waveform.vcd

sv-hazards:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_hazards.sv --top-module tb_hazards -o sv_hazards
	./obj_dir/sv_hazards
	cp waveform.vcd tb_hazards_waveform.vcd

sv-cache:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_cache.sv --top-module tb_cache -o sv_cache
	./obj_dir/sv_cache
	cp waveform.vcd tb_cache_waveform.vcd

sv-mmu:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_mmu.sv --top-module tb_mmu -o sv_mmu
	./obj_dir/sv_mmu
	cp waveform.vcd tb_mmu_waveform.vcd

sv-coverage:
	verilator --binary --trace -Irtl -Itb $(RTL) tb/tb_coverage.sv --top-module tb_coverage -o sv_coverage
	./obj_dir/sv_coverage
	cp waveform.vcd tb_coverage_waveform.vcd

# Run every split testbench in sequence (each is its own binary, own
# pass/fail tally - a failure in one doesn't stop the others, matching
# how a real regression suite reports per-suite results). Uses `-`
# so `make sv` doesn't abort after the first failing suite.
sv:
	-$(MAKE) sv-alu
	-$(MAKE) sv-branches
	-$(MAKE) sv-callret
	-$(MAKE) sv-hazards
	-$(MAKE) sv-cache
	-$(MAKE) sv-mmu
	-$(MAKE) sv-coverage

clean:
	rm -rf obj_dir *.vcd coverage.dat cov_annotated
