// Timing-measurement wrapper for the single-cycle core, registered IO
// boundary as in synth_top_pipe. The single-cycle core's combinational
// memory round trips (imem_rdata -> decode -> execute, and address ->
// dmem_rdata -> writeback) cross this boundary, so its reported Fmax
// measures the internal register-to-register slices of that loop; the
// full memory-inclusive path would be slower still on any real system.
module synth_top_sc (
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

  pulsar_sc_core u_core (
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
