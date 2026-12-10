//=============================================================
// mmu.sv
//
// A genuine two-level translation, unlike v1's single 4-entry
// direct-indexed table:
//
//   TLB (TLB_ENTRIES, fully-associative) - fast path, checked
//   every cycle a translation is requested. A TLB miss does NOT
//   necessarily mean the page is unmapped - it just means this
//   particular page's mapping isn't currently cached in the small
//   TLB, which is now genuinely smaller than the number of virtual
//   pages that exist (see cpu_pkg.sv: 8 TLB entries, 256 pages).
//
//   Page table (ptmem.sv, NUM_PAGES entries, one per VPN) - the
//   authoritative mapping. On a TLB miss, a small hardware walker
//   FSM reads the page table entry for that VPN and, if valid,
//   installs it into the TLB (evicting round-robin), then the
//   translation completes. If the page table entry itself is
//   invalid, THAT is a genuine, unrecoverable fault (same
//   halt-on-fault simplification as before - see CACHE_MMU.md for
//   why this core doesn't attempt real trap handling).
//
// WALK_LATENCY is a deliberately IMPOSED delay, not a structural
// necessity - ptmem.sv's read is combinational, so the walker
// could technically resolve in zero extra cycles. The multi-cycle
// wait here exists to model that a real page-table access is a
// real memory access (generally slower than this toy ptmem's free
// combinational read), the same way dcache.sv's multi-cycle miss
// models a real (narrow, single-ported) memory access. Worth being
// explicit about the difference: the cache's latency is a genuine
// structural consequence of a narrow backing port; the walker's
// latency here is a deliberate realism choice layered on top of an
// otherwise-instant lookup.
//
// TLB storage is flat per-field arrays (valid[]/tag[]/ppn[]),
// not an array of the packed tlb_entry_t struct - the simulator
// used for this project does not support a nonblocking assignment
// to a struct-typed array element inside a `for` loop (see
// ptmem.sv's header for the exact error). Flat arrays sidestep it.
//=============================================================
module mmu
    import cpu_pkg::*;
#(
    parameter int WALK_LATENCY = 2
)(
    input  logic                   clk,
    input  logic                   rst_n,

    // translation request - held stable by the caller for the
    // entire duration of a walk (MEM stage is held; see cpu_top.sv).
    input  logic                   req_valid,
    input  logic [ADDR_WIDTH-1:0]  vaddr,
    output logic [ADDR_WIDTH-1:0]  paddr,
    output logic                   fault,
    output logic                   busy,

    // TLBWR side-effect: writes the PAGE TABLE (not the TLB
    // directly - see cpu_pkg.sv's OP_TLBWR comment) and invalidates
    // any TLB entry currently caching that VPN, so a remap can
    // never be served stale out of the TLB.
    input  logic                   tlbwr_we,
    input  logic [VPN_WIDTH-1:0]   tlbwr_vpn,
    input  pte_t                    tlbwr_pte
);

    logic [VPN_WIDTH-1:0]    vpn;
    logic [OFFSET_WIDTH-1:0] offset;
    assign vpn    = vaddr[ADDR_WIDTH-1 -: VPN_WIDTH];
    assign offset = vaddr[OFFSET_WIDTH-1:0];

    //-----------------------------------------------------------
    // TLB: associative lookup across all entries in parallel.
    //-----------------------------------------------------------
    logic                 tlb_valid [0:TLB_ENTRIES-1];
    logic [VPN_WIDTH-1:0] tlb_tag   [0:TLB_ENTRIES-1];
    logic [VPN_WIDTH-1:0] tlb_ppn   [0:TLB_ENTRIES-1];

    logic                 tlb_hit;
    logic [VPN_WIDTH-1:0] tlb_hit_ppn;

    always_comb begin
        tlb_hit     = 1'b0;
        tlb_hit_ppn = '0;
        for (int i = 0; i < TLB_ENTRIES; i++) begin
            if (tlb_valid[i] && (tlb_tag[i] == vpn)) begin
                tlb_hit     = 1'b1;
                tlb_hit_ppn = tlb_ppn[i];
            end
        end
    end

    //-----------------------------------------------------------
    // Page table (backing store for TLB misses)
    //-----------------------------------------------------------
    pte_t pt_rd_pte;

    ptmem u_ptmem (
        .clk    (clk),
        .rst_n  (rst_n),
        .rd_vpn (vpn),
        .rd_pte (pt_rd_pte),
        .we     (tlbwr_we),
        .wr_vpn (tlbwr_vpn),
        .wr_pte (tlbwr_pte)
    );

    //-----------------------------------------------------------
    // Walker FSM
    //-----------------------------------------------------------
    typedef enum logic { W_IDLE, W_WALKING } wstate_t;
    wstate_t wstate;
    logic [$clog2(WALK_LATENCY+1)-1:0] walk_cnt;

    logic walk_complete;
    assign walk_complete = (wstate == W_WALKING) &&
                            (walk_cnt == WALK_LATENCY[$clog2(WALK_LATENCY+1)-1:0] - 1'b1);

    always_comb begin
        busy = (wstate == W_WALKING) && !walk_complete;
        if (wstate == W_IDLE && req_valid && !tlb_hit)
            busy = 1'b1;   // miss just detected this cycle - caller must see busy immediately
    end

    assign paddr = tlb_hit ? {tlb_hit_ppn, offset} : {pt_rd_pte.ppn, offset};
    assign fault = req_valid && !tlb_hit && walk_complete && !pt_rd_pte.valid;

    logic [TLB_IDX_BITS-1:0] rr_ptr;  // round-robin TLB victim pointer

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wstate   <= W_IDLE;
            walk_cnt <= '0;
            rr_ptr   <= '0;
            for (int i = 0; i < TLB_ENTRIES; i++) tlb_valid[i] <= 1'b0;
        end else begin
            case (wstate)
                W_IDLE: begin
                    if (req_valid && !tlb_hit) begin
                        wstate   <= W_WALKING;
                        walk_cnt <= '0;
                    end
                end

                W_WALKING: begin
                    if (walk_complete) begin
                        wstate <= W_IDLE;
                        if (pt_rd_pte.valid) begin
                            tlb_valid[rr_ptr] <= 1'b1;
                            tlb_tag[rr_ptr]   <= vpn;
                            tlb_ppn[rr_ptr]   <= pt_rd_pte.ppn;
                            rr_ptr            <= rr_ptr + 1'b1;
                        end
                        // else: genuine page fault - nothing to install,
                        // `fault` is already asserted combinationally above.
                    end else begin
                        walk_cnt <= walk_cnt + 1'b1;
                    end
                end

                default: wstate <= W_IDLE;
            endcase

            // TLBWR consistency: a remap must invalidate any TLB
            // entry currently caching the old mapping for that VPN.
            // Safe to do unconditionally alongside the case above -
            // TLBWR never coincides with an in-progress walk in the
            // same cycle, since only one instruction occupies the
            // MEM stage at a time and TLBWR itself never triggers a
            // walk (it bypasses translation entirely).
            if (tlbwr_we) begin
                for (int i = 0; i < TLB_ENTRIES; i++) begin
                    if (tlb_valid[i] && (tlb_tag[i] == tlbwr_vpn))
                        tlb_valid[i] <= 1'b0;
                end
            end
        end
    end

endmodule : mmu
