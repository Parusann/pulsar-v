// cocotb wrapper for the single-cycle core: clock and reset are driven by the
// test, program comes from +hex=, and completion is reported through status
// outputs instead of $finish so the test framework stays in control.
module tb_sc_cocotb (
    input  logic        clk_i,
    input  logic        rst_i,
    output logic        tohost_hit_o,
    output logic [31:0] tohost_val_o,
    output logic        exit_hit_o,
    output logic [31:0] exit_code_o,
    output logic        putchar_stb_o,
    output logic [7:0]  putchar_data_o
);
  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0] dmem_wstrb;
  logic dmem_re;

  pulsar_sc_core #(
      .ResetPc(32'h8000_0000)
  ) u_core (
      .clk_i(clk_i),
      .rst_i(rst_i),
      .imem_addr_o(imem_addr),
      .imem_rdata_i(imem_rdata),
      .dmem_addr_o(dmem_addr),
      .dmem_re_o(dmem_re),
      .dmem_wstrb_o(dmem_wstrb),
      .dmem_wdata_o(dmem_wdata),
      .dmem_rdata_i(dmem_rdata)
  );

  pulsar_mem_model #(
      .SyncRead(1'b0),
      .MemWords(1048576)
  ) u_mem (
      .clk_i(clk_i),
      .iaddr_i(imem_addr),
      .irdata_o(imem_rdata),
      .daddr_i(dmem_addr),
      .dwstrb_i(dmem_wstrb),
      .dwdata_i(dmem_wdata),
      .drdata_o(dmem_rdata)
  );

  logic unused_re;
  assign unused_re = dmem_re;

  logic [31:0] tohost_addr;
  initial begin
    tohost_addr = 32'h0;
    void'($value$plusargs("tohost=%h", tohost_addr));
  end

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      tohost_hit_o <= 1'b0;
      tohost_val_o <= 32'b0;
      exit_hit_o <= 1'b0;
      exit_code_o <= 32'b0;
      putchar_stb_o <= 1'b0;
      putchar_data_o <= 8'b0;
    end else begin
      putchar_stb_o <= 1'b0;
      if (dmem_wstrb != 4'b0000) begin
        if (dmem_addr == 32'h1000_0000) begin
          putchar_stb_o <= 1'b1;
          putchar_data_o <= dmem_wdata[7:0];
        end else if (dmem_addr == 32'h1000_0008) begin
          exit_hit_o <= 1'b1;
          exit_code_o <= dmem_wdata;
        end else if (tohost_addr != 32'h0 && dmem_addr == tohost_addr) begin
          tohost_hit_o <= 1'b1;
          tohost_val_o <= dmem_wdata;
        end
      end
    end
  end
endmodule
