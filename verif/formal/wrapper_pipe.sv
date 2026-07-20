// riscv-formal wrapper for the pipelined core. Both memories answer with
// unconstrained data every cycle, so the proofs hold for any program and any
// memory contents; the core's instruction-hold register makes stalls safe
// without any stability assumptions.
module rvfi_wrapper (
    input clock,
    input reset,
    `RVFI_OUTPUTS
);
  (* keep *) `rvformal_rand_reg [31:0] imem_rdata;
  (* keep *) `rvformal_rand_reg [31:0] dmem_rdata;

  (* keep *) wire [31:0] imem_addr;
  (* keep *) wire [31:0] dmem_addr;
  (* keep *) wire dmem_re;
  (* keep *) wire [3:0] dmem_wstrb;
  (* keep *) wire [31:0] dmem_wdata;

  pulsar_core uut (
      .clk_i(clock),
      .rst_i(reset),
      .imem_addr_o(imem_addr),
      .imem_rdata_i(imem_rdata),
      .dmem_addr_o(dmem_addr),
      .dmem_re_o(dmem_re),
      .dmem_wstrb_o(dmem_wstrb),
      .dmem_wdata_o(dmem_wdata),
      .dmem_rdata_i(dmem_rdata),
      `RVFI_CONN
  );
endmodule
