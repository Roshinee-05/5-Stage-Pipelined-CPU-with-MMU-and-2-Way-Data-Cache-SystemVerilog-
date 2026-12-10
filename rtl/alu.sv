//=============================================================
// alu.sv
// Combinational ALU. Flags are computed from the result every
// cycle; the EX stage decides whether to actually latch them
// (write_flags control bit).
//=============================================================
module alu
    import cpu_pkg::*;
(
    input  logic [DATA_WIDTH-1:0] a,
    input  logic [DATA_WIDTH-1:0] b,
    input  alu_op_t               op,
    output logic [DATA_WIDTH-1:0] result,
    output flags_t                flags_out
);

    logic [DATA_WIDTH:0] wide_result;

    always_comb begin
        case (op)
            ALU_ADD:  wide_result = {1'b0, a} + {1'b0, b};
            ALU_SUB:  wide_result = {1'b0, a} - {1'b0, b};
            ALU_AND:  wide_result = {1'b0, a & b};
            ALU_OR:   wide_result = {1'b0, a | b};
            ALU_XOR:  wide_result = {1'b0, a ^ b};
            ALU_NOT:  wide_result = {1'b0, ~a};
            ALU_INC:  wide_result = {1'b0, a} + 9'd1;
            ALU_DEC:  wide_result = {1'b0, a} - 9'd1;
            ALU_CMP:  wide_result = {1'b0, a} - {1'b0, b};
            ALU_PASS: wide_result = {1'b0, a};
            default:  wide_result = {1'b0, a};
        endcase
    end

    assign result      = wide_result[DATA_WIDTH-1:0];
    assign flags_out.z = (result == '0);
    assign flags_out.c = wide_result[DATA_WIDTH];
    assign flags_out.n = result[DATA_WIDTH-1];

endmodule : alu
