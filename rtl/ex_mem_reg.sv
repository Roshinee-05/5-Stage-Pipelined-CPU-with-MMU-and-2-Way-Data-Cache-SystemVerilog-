//=============================================================
// ex_mem_reg.sv
//
// Priority: flush > hold > capture. No bubble concept here (unlike
// id_ex_reg) - ex_mem never independently decides to discard an
// incoming instruction; it only ever holds (waiting on a cache
// miss) or gets flushed (a control hazard resolving elsewhere).
//
// flush : force to a bubble (used when RET resolves in MEM and
//         the instruction currently in EX must be squashed).
// hold  : keep the CURRENT contents unchanged (used while dcache
//         is busy servicing a miss for the instruction sitting
//         HERE - it must not be overwritten by whatever's in
//         id_ex, and must not advance into mem_wb until the miss
//         resolves - see cpu_top.sv's mem_wb_in.valid gating,
//         which is what actually delays the WB commit; this hold
//         just stops ex_mem's own contents from changing under it).
//=============================================================
module ex_mem_reg
    import cpu_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        hold,
    input  ex_mem_t      in_bundle,
    output ex_mem_t      out_bundle
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_bundle <= '0;
            out_bundle.ctrl <= ctrl_bubble();
        end else if (flush) begin
            out_bundle       <= '0;
            out_bundle.ctrl  <= ctrl_bubble();
            out_bundle.valid <= 1'b0;
        end else if (hold) begin
            out_bundle <= out_bundle;
        end else begin
            out_bundle <= in_bundle;
        end
    end

endmodule : ex_mem_reg
