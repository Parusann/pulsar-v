// 32 x 32-bit register file, two combinational read ports, one synchronous
// write port. x0 reads as zero and is never written.
//
// WriteBypass forwards an in-flight write to a same-cycle read of the same
// register. The pipelined core enables it (writeback and decode share a
// cycle); the single-cycle core disables it (a read must observe the state
// before the instruction's own writeback).
module pulsar_regfile #(
    parameter bit WriteBypass = 1'b0
) (
    input  logic        clk_i,
    input  logic        we_i,
    input  logic [4:0]  waddr_i,
    input  logic [31:0] wdata_i,
    input  logic [4:0]  raddr1_i,
    output logic [31:0] rdata1_o,
    input  logic [4:0]  raddr2_i,
    output logic [31:0] rdata2_o
);
  logic [31:0] regs[32];

  logic write_en;
  assign write_en = we_i && (waddr_i != 5'd0);

  always_ff @(posedge clk_i) begin
    if (write_en) begin
      regs[waddr_i] <= wdata_i;
    end
  end

  always_comb begin
    if (raddr1_i == 5'd0) begin
      rdata1_o = 32'b0;
    end else if (WriteBypass && write_en && (waddr_i == raddr1_i)) begin
      rdata1_o = wdata_i;
    end else begin
      rdata1_o = regs[raddr1_i];
    end
  end

  always_comb begin
    if (raddr2_i == 5'd0) begin
      rdata2_o = 32'b0;
    end else if (WriteBypass && write_en && (waddr_i == raddr2_i)) begin
      rdata2_o = wdata_i;
    end else begin
      rdata2_o = regs[raddr2_i];
    end
  end
endmodule
