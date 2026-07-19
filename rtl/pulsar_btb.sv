// Direct-mapped branch target buffer with 2-bit saturating direction
// counters. Indexed by pc[$clog2(Entries)+1:2] with a full tag, so two
// different PCs never alias; a stale entry (same PC, changed code) simply
// mispredicts once and is killed by the core.
//
// Allocation policy: entries are installed only when a control-flow
// instruction actually redirects (taken branch, jal, jalr), starting at
// weak-taken; jumps saturate immediately. A not-taken branch weakens its
// existing entry but never allocates.
module pulsar_btb #(
    parameter int unsigned Entries = 32
) (
    input  logic        clk_i,
    input  logic        rst_i,

    // Fetch-side lookup (combinational)
    input  logic [31:0] lookup_pc_i,
    output logic        hit_o,
    output logic        pred_taken_o,
    output logic [31:0] target_o,

    // Execute-side resolution
    input  logic        up_en_i,      // control-flow instruction resolved
    input  logic [31:0] up_pc_i,
    input  logic        up_taken_i,
    input  logic [31:0] up_target_i,
    input  logic        up_is_jump_i,
    input  logic        up_kill_i     // stale entry hit on a non-control-flow pc
);
  localparam int unsigned IdxW = $clog2(Entries);
  localparam int unsigned TagW = 30 - IdxW;

  logic [Entries-1:0] valid_q;
  logic [TagW-1:0] tag_q[Entries];
  logic [29:0] target_q[Entries];
  logic [1:0] ctr_q[Entries];
  logic [Entries-1:0] jump_q;

  logic [IdxW-1:0] lu_idx, up_idx;
  logic [TagW-1:0] lu_tag, up_tag;
  assign lu_idx = lookup_pc_i[IdxW+1:2];
  assign lu_tag = lookup_pc_i[31:IdxW+2];
  assign up_idx = up_pc_i[IdxW+1:2];
  assign up_tag = up_pc_i[31:IdxW+2];

  assign hit_o = valid_q[lu_idx] && (tag_q[lu_idx] == lu_tag);
  assign pred_taken_o = hit_o && (jump_q[lu_idx] || ctr_q[lu_idx][1]);
  assign target_o = {target_q[lu_idx], 2'b00};

  logic up_match;
  assign up_match = valid_q[up_idx] && (tag_q[up_idx] == up_tag);

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      valid_q <= '0;
    end else if (up_kill_i) begin
      valid_q[up_idx] <= 1'b0;
    end else if (up_en_i) begin
      if (up_taken_i) begin
        valid_q[up_idx] <= 1'b1;
        tag_q[up_idx] <= up_tag;
        target_q[up_idx] <= up_target_i[31:2];
        jump_q[up_idx] <= up_is_jump_i;
        if (up_is_jump_i) ctr_q[up_idx] <= 2'b11;
        else if (!up_match) ctr_q[up_idx] <= 2'b10;
        else if (ctr_q[up_idx] != 2'b11) ctr_q[up_idx] <= ctr_q[up_idx] + 2'b01;
      end else if (up_match) begin
        if (ctr_q[up_idx] != 2'b00) ctr_q[up_idx] <= ctr_q[up_idx] - 2'b01;
      end
    end
  end

  // Targets and PCs are 4-aligned in this RV32I implementation
  logic unused_lsb;
  assign unused_lsb = ^{up_target_i[1:0], lookup_pc_i[1:0], up_pc_i[1:0]};
endmodule
