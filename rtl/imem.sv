//=============================================================
// imem.sv
// Instruction memory (ROM-like). Combinational read so the IF
// stage gets the instruction in the same cycle it presents PC.
//
// Two ways to load a program:
//   1. $readmemh(INIT_FILE) at time 0 - what a standalone
//      `make run` uses (sim/program.hex).
//   2. The ld_en/ld_addr/ld_instr backdoor port - a synchronous
//      write a testbench can drive to inject a *different*
//      program per test case without recompiling. This is a
//      normal verification pattern for a teaching/sim-only
//      memory model; a real synthesizable ROM wouldn't have it.
//=============================================================
module imem
    import cpu_pkg::*;
#(
    parameter string INIT_FILE = "sim/program.hex"
)(
    input  logic                       clk,
    input  logic [ADDR_WIDTH-1:0]      addr,
    output logic [INSTR_WIDTH-1:0]     instr,
    // backdoor test-load port
    input  logic                       ld_en,
    input  logic [ADDR_WIDTH-1:0]      ld_addr,
    input  logic [INSTR_WIDTH-1:0]     ld_instr
);

    logic [INSTR_WIDTH-1:0] mem [0:IMEM_DEPTH-1];

    initial begin
        // Every location defaults to NOP so an empty/short program
        // doesn't read garbage past its last instruction. At this
        // depth (65536) this loop only costs elaboration time, not
        // simulated runtime cycles.
        for (int i = 0; i < IMEM_DEPTH; i++) mem[i] = '0;
        $readmemh(INIT_FILE, mem);
    end

    always_ff @(posedge clk) begin
        if (ld_en) mem[ld_addr] <= ld_instr;
    end

    assign instr = mem[addr];

endmodule : imem
