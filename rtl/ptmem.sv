//=============================================================
// ptmem.sv
//
// Page table storage: one entry per virtual page (NUM_PAGES
// entries, indexed directly by VPN - a page table is physical
// memory by definition, so it's never itself translated).
//
// Reset state: every entry valid, ppn == vpn (identity mapping) -
// same backward-compatibility reasoning as before (see
// CACHE_MMU.md): a program that never issues TLBWR sees no
// behavioral difference from having no MMU at all.
//
// Storage is two flat arrays (valid[], ppn[]) rather than one
// array of the packed pte_t struct - the simulator used for this
// project does not support a nonblocking assignment to a struct-
// typed array element inside a `for` loop ("%Error-BLKLOOPINIT:
// Delayed assignment to array inside for loops" on that exact
// pattern). Flat per-field arrays sidestep it and are simulation/
// synthesis equivalent either way.
//
// Single port, synchronous write (from TLBWR, in cpu_top's MEM
// stage), combinational read (from the MMU's walker FSM).
//=============================================================
module ptmem
    import cpu_pkg::*;
(
    input  logic                   clk,
    input  logic                   rst_n,

    input  logic [VPN_WIDTH-1:0]   rd_vpn,
    output pte_t                    rd_pte,

    input  logic                   we,
    input  logic [VPN_WIDTH-1:0]   wr_vpn,
    input  pte_t                    wr_pte
);

    logic                  pt_valid [0:NUM_PAGES-1];
    logic [VPN_WIDTH-1:0]  pt_ppn   [0:NUM_PAGES-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Blocking assignment here is deliberate, not a mistake:
            // the simulator used for this project does not support
            // a nonblocking assignment to an array inside a `for`
            // loop at this size (confirmed directly - see header).
            // Blocking assignment in a pure reset-to-constant loop
            // with no cross-iteration dependency is semantically
            // identical and is the documented workaround for this
            // exact pattern.
            /* verilator lint_off BLKSEQ */
            for (int i = 0; i < NUM_PAGES; i++) begin
                pt_valid[i] = 1'b1;
                pt_ppn[i]   = i[VPN_WIDTH-1:0];  // identity mapping
            end
            /* verilator lint_on BLKSEQ */
        end else if (we) begin
            pt_valid[wr_vpn] <= wr_pte.valid;
            pt_ppn[wr_vpn]   <= wr_pte.ppn;
        end
    end

    assign rd_pte.valid = pt_valid[rd_vpn];
    assign rd_pte.ppn   = pt_ppn[rd_vpn];

endmodule : ptmem
