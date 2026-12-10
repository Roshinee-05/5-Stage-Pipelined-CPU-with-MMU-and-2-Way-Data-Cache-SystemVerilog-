//=============================================================
// hazard_unit.sv
//
// Data hazards (RAW): this design uses stalling, not forwarding.
// Because this is an accumulator machine, almost every
// instruction reads A, so back-to-back ALU ops will stall a lot.
// That's a known, callable-out limitation - adding an EX/MEM and
// MEM/WB forwarding mux to feed the ALU inputs directly (instead
// of stalling) is the natural next step / good extension to
// implement yourself once the stalling version is verified.
//
// Control hazards: branch target for JMP/JZ/JNZ/CALL is known
// combinationally in ID (absolute addressing - no adder needed),
// so those resolve with a 1-cycle penalty (flush the instruction
// that was fetched right behind the branch). RET's target comes
// from the stack, which isn't read until MEM, so it resolves with
// a 3-cycle penalty (flush IF/ID, ID/EX and EX/MEM).
//=============================================================
module hazard_unit
    import cpu_pkg::*;
(
    /* verilator lint_off UNUSEDSIGNAL */
    input  if_id_t   if_id,        // reserved for future forwarding/hazard extensions
    input  ctrl_t    id_ctrl,      // freshly decoded ctrl for the instruction currently in ID
    input  id_ex_t   id_ex,
    input  ex_mem_t  ex_mem,
    input  mem_wb_t  mem_wb,
    /* verilator lint_on UNUSEDSIGNAL */

    input  logic     branch_taken_id,   // from ID stage branch resolution
    input  logic     ret_taken_mem,     // from MEM stage (RET target ready)

    output logic     stall_pc,
    output logic     bubble_id_ex,
    output logic     flush_if_id,
    output logic     flush_id_ex,
    output logic     flush_ex_mem
);

    logic raw_hazard;

    always_comb begin
        raw_hazard = 1'b0;

        // A hazard: instruction in ID reads A, and some older
        // in-flight instruction - in EX, MEM, *or* currently
        // sitting in the MEM/WB register - will write A. The
        // MEM/WB case matters because its regfile write and this
        // ID-stage combinational read happen on the very same
        // clock edge; the new value isn't visible until next cycle.
        if (id_ctrl.reads_a &&
            ((id_ex.valid  && id_ex.ctrl.reg_write_a)  ||
             (ex_mem.valid && ex_mem.ctrl.reg_write_a) ||
             (mem_wb.valid && mem_wb.ctrl.reg_write_a)))
            raw_hazard = 1'b1;

        // B hazard
        if (id_ctrl.reads_b &&
            ((id_ex.valid  && id_ex.ctrl.reg_write_b)  ||
             (ex_mem.valid && ex_mem.ctrl.reg_write_b) ||
             (mem_wb.valid && mem_wb.ctrl.reg_write_b)))
            raw_hazard = 1'b1;

        // Flags hazard (JZ/JNZ waiting on a pending ALU/CMP result)
        if (id_ctrl.reads_flags &&
            ((id_ex.valid  && id_ex.ctrl.write_flags)  ||
             (ex_mem.valid && ex_mem.ctrl.write_flags) ||
             (mem_wb.valid && mem_wb.ctrl.write_flags)))
            raw_hazard = 1'b1;
    end

    // --- Outputs ---------------------------------------------------
    // stall_pc here is the RAW-hazard-only component; cpu_top ORs in
    // the cache-miss structural stall (mem_stall) to get the final
    // stall_pc used to hold if_id/pc - see cpu_top.sv.
    assign stall_pc    = raw_hazard;
    assign bubble_id_ex = raw_hazard;

    // Control hazard flushes take priority over / combine with stalls.
    //
    // branch_taken_id fires the same cycle the branch/CALL instruction
    // itself is being captured into id_ex - so it must only flush
    // if_id (the one wrong-path instruction speculatively fetched
    // right behind it), never id_ex (that would discard the branch
    // instruction itself instead of the wrong-path one).
    //
    // ret_taken_mem resolves two stages later, so by the time it
    // fires, up to three wrong-path instructions are already sitting
    // in if_id/id_ex/ex_mem and all three need flushing.
    assign flush_if_id  = branch_taken_id | ret_taken_mem;
    assign flush_id_ex  = ret_taken_mem;
    assign flush_ex_mem = ret_taken_mem;

endmodule : hazard_unit
