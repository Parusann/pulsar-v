// Timing-measurement wrapper for the pipelined core: every input and output
// is registered so nextpnr measures the core's internal FF-to-FF paths
// rather than routing to arbitrary auto-placed package pins. This models the
// core's real deployment boundary (BRAM and bus registers on all sides).
module synth_top_pipe (
    input  logic        clk_i,
    input  logic        rst_i,
    input  logic [31:0] imem_rdata_i,
    input  logic [31:0] dmem_rdata_i,
    output logic [31:0] imem_addr_o,
    output logic [31:0] dmem_addr_o,
    output logic        dmem_re_o,
    output logic [3:0]  dmem_wstrb_o,
    output logic [31:0] dmem_wdata_o
);
  logic rst_q;
  logic [31:0] imem_rdata_q, dmem_rdata_q;
  logic [31:0] imem_addr_w, dmem_addr_w, dmem_wdata_w;
  logic [3:0] dmem_wstrb_w;
  logic dmem_re_w;

  always_ff @(posedge clk_i) begin
    rst_q <= rst_i;
    imem_rdata_q <= imem_rdata_i;
    dmem_rdata_q <= dmem_rdata_i;
    imem_addr_o <= imem_addr_w;
    dmem_addr_o <= dmem_addr_w;
    dmem_re_o <= dmem_re_w;
    dmem_wstrb_o <= dmem_wstrb_w;
    dmem_wdata_o <= dmem_wdata_w;
  end

  pulsar_core u_core (
      .clk_i(clk_i),
      .rst_i(rst_q),
      .imem_addr_o(imem_addr_w),
      .imem_rdata_i(imem_rdata_q),
      .dmem_addr_o(dmem_addr_w),
      .dmem_re_o(dmem_re_w),
      .dmem_wstrb_o(dmem_wstrb_w),
      .dmem_wdata_o(dmem_wdata_w),
      .dmem_rdata_i(dmem_rdata_q)
  );
endmodule
