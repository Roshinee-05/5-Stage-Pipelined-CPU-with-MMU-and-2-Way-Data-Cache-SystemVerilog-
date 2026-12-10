//=============================================================
// dcache.sv
//
// 2-way set-associative, write-back, write-allocate data cache -
// upgraded from a direct-mapped design specifically to add real
// associativity and a genuine replacement policy (LRU), which a
// direct-mapped cache has no need for (each address maps to
// exactly one line, so there's nothing to choose between).
//
// Physical address breakdown (16 bits total):
//   [15:7] tag (9b)  [6:3] set index (4b)  [2:0] block offset (3b)
//   -> 16 sets x 2 ways x 8 bytes/line = 256 bytes cached.
//
// Storage is flat per-way arrays (valid[way][set], not one array
// of a packed struct) - the simulator used for this project does
// not support a nonblocking assignment to a struct-typed array
// element inside a `for` loop (see ptmem.sv's header for the exact
// error this produces). Flat arrays sidestep it.
//
// Miss handling reuses the same byte-burst approach as the v1
// direct-mapped design (IDLE -> WRITEBACK -> REFILL, one byte per
// cycle over the single-ported backing memory) - that mechanism
// was already verified correct; what's NEW here is choosing WHICH
// WAY to evict, which a direct-mapped cache never had to do.
//
// Victim selection: prefer an empty (invalid) way first; only
// evict a valid line if both ways in the set are occupied, using a
// true LRU bit per set (updated on every hit AND every fill, not
// just misses - see lru_touch below).
//=============================================================
module dcache
    import cpu_pkg::*;
(
    input  logic                      clk,
    input  logic                      rst_n,

    // CPU (MEM stage) side - held stable by the caller for the
    // entire duration of a miss.
    input  logic                      req_valid,
    input  logic                      req_we,
    input  logic [ADDR_WIDTH-1:0]     req_addr,   // physical
    input  logic [DATA_WIDTH-1:0]     req_wdata,
    output logic [DATA_WIDTH-1:0]     rdata,
    output logic                      busy,
    output logic                      hit,

    // Backing memory side (connects straight to dmem.sv's port)
    output logic [ADDR_WIDTH-1:0]     mem_addr,
    output logic [DATA_WIDTH-1:0]     mem_wdata,
    output logic                      mem_we,
    input  logic [DATA_WIDTH-1:0]     mem_rdata
);

    localparam int LB   = CACHE_LINE_BYTES;
    localparam int SETS = CACHE_NUM_SETS;
    localparam int WAYS = CACHE_WAYS; // this design specifically assumes 2

    typedef enum logic [1:0] { S_IDLE, S_WRITEBACK, S_REFILL } state_t;
    state_t state, next_state;

    // Flat per-way storage.
    logic [CACHE_TAG_BITS-1:0]   tag_arr   [0:WAYS-1][0:SETS-1];
    logic                        valid_arr [0:WAYS-1][0:SETS-1];
    logic                        dirty_arr [0:WAYS-1][0:SETS-1];
    logic [DATA_WIDTH-1:0]       data_arr  [0:WAYS-1][0:SETS-1][0:LB-1];
    logic                        lru_arr   [0:SETS-1]; // 0: way0 MRU (evict way1) 1: way1 MRU (evict way0)

    logic [CACHE_TAG_BITS-1:0]   req_tag;
    logic [CACHE_INDEX_BITS-1:0] req_index;
    logic [CACHE_OFFSET_BITS-1:0] req_offset;

    assign req_tag    = req_addr[ADDR_WIDTH-1 -: CACHE_TAG_BITS];
    assign req_index  = req_addr[CACHE_OFFSET_BITS +: CACHE_INDEX_BITS];
    assign req_offset = req_addr[CACHE_OFFSET_BITS-1:0];

    // Per-way hit detection, then pick whichever way hit (only one
    // ever can, given both ways in a set never hold the same tag).
    logic hit_way0, hit_way1;
    assign hit_way0 = valid_arr[0][req_index] && (tag_arr[0][req_index] == req_tag);
    assign hit_way1 = valid_arr[1][req_index] && (tag_arr[1][req_index] == req_tag);
    assign hit = hit_way0 || hit_way1;

    logic hit_way_sel;              // 0 or 1 - which way hit (meaningless if !hit)
    assign hit_way_sel = hit_way1;  // hit_way0 and hit_way1 are mutually exclusive when hit=1

    // Victim way for a miss: prefer an empty way, else the LRU way.
    logic victim_way_comb;
    assign victim_way_comb =
        !valid_arr[0][req_index] ? 1'b0 :
        !valid_arr[1][req_index] ? 1'b1 :
        (lru_arr[req_index] == 1'b0) ? 1'b1 : 1'b0; // lru==0 means way0 MRU -> evict way1

    // Latched for the duration of a miss - the victim decision is
    // made once, in S_IDLE, and must stay stable through the whole
    // multi-cycle writeback/refill sequence that follows.
    logic victim_way_reg;

    logic victim_dirty;
    assign victim_dirty = valid_arr[victim_way_comb][req_index] && dirty_arr[victim_way_comb][req_index];

    logic [$clog2(LB)-1:0] byte_cnt, byte_cnt_next;

    //-----------------------------------------------------------
    // Next-state logic
    //-----------------------------------------------------------
    always_comb begin
        next_state    = state;
        byte_cnt_next = byte_cnt;

        case (state)
            S_IDLE: begin
                byte_cnt_next = '0;
                if (req_valid && !hit)
                    next_state = victim_dirty ? S_WRITEBACK : S_REFILL;
            end

            S_WRITEBACK: begin
                if (byte_cnt == LB[$clog2(LB)-1:0] - 1'b1) begin
                    next_state    = S_REFILL;
                    byte_cnt_next = '0;
                end else begin
                    byte_cnt_next = byte_cnt + 1'b1;
                end
            end

            S_REFILL: begin
                if (byte_cnt == LB[$clog2(LB)-1:0] - 1'b1) begin
                    next_state    = S_IDLE;
                    byte_cnt_next = '0;
                end else begin
                    byte_cnt_next = byte_cnt + 1'b1;
                end
            end

            default: next_state = S_IDLE;
        endcase
    end

    logic completing_refill_byte;
    assign completing_refill_byte = (state == S_REFILL) && (byte_cnt == LB[$clog2(LB)-1:0] - 1'b1);

    assign busy = (state == S_WRITEBACK) ||
                  (state == S_REFILL && !completing_refill_byte) ||
                  (state == S_IDLE && req_valid && !hit);

    //-----------------------------------------------------------
    // Backing-memory port driving. Uses victim_way_reg (the
    // latched decision) once a miss sequence is underway.
    //-----------------------------------------------------------
    always_comb begin
        mem_addr  = '0;
        mem_wdata = '0;
        mem_we    = 1'b0;
        if (state == S_WRITEBACK) begin
            mem_addr  = {tag_arr[victim_way_reg][req_index], req_index, byte_cnt};
            mem_wdata = data_arr[victim_way_reg][req_index][byte_cnt];
            mem_we    = 1'b1;
        end else if (state == S_REFILL) begin
            mem_addr = {req_tag, req_index, byte_cnt};
            mem_we   = 1'b0;
        end
    end

    //-----------------------------------------------------------
    // Read data: hit path reads directly out of whichever way hit.
    // The refill-completing path bypasses to mem_rdata only for the
    // exact byte being fetched THIS cycle (see cache design notes
    // in CACHE_MMU.md for why this specific gating matters - a
    // previous version of this bypass had a real bug here).
    //-----------------------------------------------------------
    logic offset_is_inflight;
    assign offset_is_inflight = (state == S_REFILL) && (req_offset == byte_cnt);

    assign rdata = offset_is_inflight ? mem_rdata :
                   hit                ? data_arr[hit_way_sel][req_index][req_offset] :
                                        data_arr[victim_way_reg][req_index][req_offset];

    //-----------------------------------------------------------
    // Sequential state + storage update
    //-----------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_IDLE;
            byte_cnt       <= '0;
            victim_way_reg <= 1'b0;
            /* verilator lint_off BLKSEQ */
            for (int w = 0; w < WAYS; w++) begin
                for (int s = 0; s < SETS; s++) begin
                    valid_arr[w][s] = 1'b0;
                    dirty_arr[w][s] = 1'b0;
                end
            end
            for (int s = 0; s < SETS; s++) begin
                lru_arr[s] = 1'b0;
            end
            /* verilator lint_on BLKSEQ */
        end else begin
            state    <= next_state;
            byte_cnt <= byte_cnt_next;

            // Latch the victim way the cycle a miss is detected.
            if (state == S_IDLE && req_valid && !hit) begin
                victim_way_reg <= victim_way_comb;
            end

            // Hit path: same-cycle write, zero extra latency.
            if (state == S_IDLE && req_valid && hit && req_we) begin
                data_arr[hit_way_sel][req_index][req_offset] <= req_wdata;
                dirty_arr[hit_way_sel][req_index]            <= 1'b1;
            end
            // Any hit (read or write) marks that way as most
            // recently used for this set's LRU tracking.
            if (state == S_IDLE && req_valid && hit) begin
                lru_arr[req_index] <= hit_way_sel;
            end

            // Refill path: capture each byte as it streams in, into
            // the LATCHED victim way.
            if (state == S_REFILL) begin
                data_arr[victim_way_reg][req_index][byte_cnt] <= mem_rdata;
            end

            // Refill completing this cycle: commit the new tag,
            // mark clean, mark this way as MRU, and - for a write
            // miss (write-allocate) - immediately overwrite the
            // just-filled byte with the pending write data instead.
            if (completing_refill_byte) begin
                tag_arr[victim_way_reg][req_index]   <= req_tag;
                valid_arr[victim_way_reg][req_index] <= 1'b1;
                lru_arr[req_index]                   <= victim_way_reg;
                if (req_we) begin
                    data_arr[victim_way_reg][req_index][req_offset] <= req_wdata;
                    dirty_arr[victim_way_reg][req_index]            <= 1'b1;
                end else begin
                    dirty_arr[victim_way_reg][req_index] <= 1'b0;
                end
            end
        end
    end

endmodule : dcache
