//=============================================================
// id_ex_reg.sv
//
// Priority: flush > hold > bubble > capture.
//
// bubble : force this slot to a NOP next cycle (used when the
//          hazard unit stalls fetch/decode for a RAW hazard - the
//          instruction BEHIND the stalled one must not advance into
//          EX yet; the stalled instruction itself is safely held in
//          if_id, not here).
// hold   : keep the CURRENT contents unchanged (used when a cache
//          miss further down the pipeline, in MEM, is stalling -
//          the instruction currently sitting in id_ex must wait
//          for ex_mem to free up, not be discarded or replaced).
//          This is a genuinely different need from bubble: bubble
//          discards what WOULD have been captured because the
//          upstream instruction isn't ready; hold preserves what's
//          ALREADY here because downstream isn't ready yet.
// flush  : force to a bubble (used on a taken branch/RET).
//=============================================================
module id_ex_reg
    import cpu_pkg::*;
(
    input  logic       clk,
    input  logic       rst_n,
    input  logic       bubble,
    input  logic       hold,
    input  logic       flush,
    input  id_ex_t      in_bundle,
    output id_ex_t      out_bundle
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
        end else if (bubble) begin
            out_bundle       <= '0;
            out_bundle.ctrl  <= ctrl_bubble();
            out_bundle.valid <= 1'b0;
        end else begin
            out_bundle <= in_bundle;
        end
    end

endmodule : id_ex_reg
