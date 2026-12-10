//=============================================================
// if_id_reg.sv
// stall  : hold current contents (used during a RAW hazard stall)
// flush  : force to a bubble (used on a taken branch)
// flush has priority over stall.
//=============================================================
module if_id_reg
    import cpu_pkg::*;
(
    input  logic       clk,
    input  logic       rst_n,
    input  logic       stall,
    input  logic       flush,
    input  if_id_t      in_bundle,
    output if_id_t      out_bundle
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_bundle <= '0;
        end else if (flush) begin
            out_bundle       <= '0;
            out_bundle.valid <= 1'b0;
        end else if (!stall) begin
            out_bundle <= in_bundle;
        end
        // else: hold current value (stall)
    end

endmodule : if_id_reg
