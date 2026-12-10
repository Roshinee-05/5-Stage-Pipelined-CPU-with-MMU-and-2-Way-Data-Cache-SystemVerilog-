//=============================================================
// dmem.sv
// Single read/write port data memory, also used for the stack.
// The MEM stage muxes the address between the LOAD/STORE
// operand and the stack pointer depending on the instruction.
// Synchronous write, combinational read (classic single-port
// RAM model - fine for a teaching CPU, call out as a
// simplification vs. a real synchronous-read SRAM).
//=============================================================
module dmem
    import cpu_pkg::*;
(
    input  logic                     clk,
    input  logic [ADDR_WIDTH-1:0]    addr,
    input  logic [DATA_WIDTH-1:0]    wdata,
    input  logic                     we,
    output logic [DATA_WIDTH-1:0]    rdata
);

    logic [DATA_WIDTH-1:0] mem [0:DMEM_DEPTH-1];

    initial begin
        for (int i = 0; i < DMEM_DEPTH; i++) mem[i] = '0;
    end

    always_ff @(posedge clk) begin
        if (we) mem[addr] <= wdata;
    end

    assign rdata = mem[addr];

endmodule : dmem
