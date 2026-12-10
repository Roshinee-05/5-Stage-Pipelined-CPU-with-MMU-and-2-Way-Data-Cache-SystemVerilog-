//=============================================================
// mem_wb_reg.sv
// Last pipeline register - no flush needed, nothing downstream
// to protect (WB always commits whatever reaches it).
//=============================================================
module mem_wb_reg
    import cpu_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  mem_wb_t      in_bundle,
    output mem_wb_t      out_bundle
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_bundle <= '0;
            out_bundle.ctrl <= ctrl_bubble();
        end else begin
            out_bundle <= in_bundle;
        end
    end

endmodule : mem_wb_reg
