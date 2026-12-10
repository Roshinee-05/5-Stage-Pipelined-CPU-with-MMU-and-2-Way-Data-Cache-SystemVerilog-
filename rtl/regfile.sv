//=============================================================
// regfile.sv
// Architectural state: A, B, C, flags. Single write source (WB
// stage), combinational read (consumed by ID stage).
//=============================================================
module regfile
    import cpu_pkg::*;
(
    input  logic                     clk,
    input  logic                     rst_n,

    input  logic                     we_a,
    input  logic [DATA_WIDTH-1:0]    wdata_a,
    input  logic                     we_b,
    input  logic [DATA_WIDTH-1:0]    wdata_b,
    input  logic                     we_c,
    input  logic [DATA_WIDTH-1:0]    wdata_c,
    input  logic                     we_flags,
    input  flags_t                   wflags,

    output logic [DATA_WIDTH-1:0]    a_out,
    output logic [DATA_WIDTH-1:0]    b_out,
    output logic [DATA_WIDTH-1:0]    c_out,
    output flags_t                   flags_out
);

    logic [DATA_WIDTH-1:0] reg_a, reg_b, reg_c;
    flags_t                reg_flags;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reg_a     <= '0;
            reg_b     <= '0;
            reg_c     <= '0;
            reg_flags <= '0;
        end else begin
            if (we_a)     reg_a     <= wdata_a;
            if (we_b)     reg_b     <= wdata_b;
            if (we_c)     reg_c     <= wdata_c;
            if (we_flags) reg_flags <= wflags;
        end
    end

    assign a_out     = reg_a;
    assign b_out     = reg_b;
    assign c_out     = reg_c;
    assign flags_out = reg_flags;

endmodule : regfile
