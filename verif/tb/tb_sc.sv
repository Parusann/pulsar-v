// Standalone testbench for the single-cycle core: runs a +hex= program to
// completion. Termination and I/O:
//   +tohost=<hex addr> : riscv-tests protocol; 1 -> TOHOST_PASS, else
//                        TOHOST_FAIL testnum=(value>>1)
//   0x1000_0000 write  : putchar (low byte to stdout)
//   0x1000_0008 write  : TB_EXIT code=<value>, end simulation
//   +max_cycles=<n>    : watchdog (default 2,000,000)
//   +vcd=<file>        : dump waves
module tb_sc;
  logic clk;
  logic rst = 1'b1;

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0] dmem_wstrb;
  logic dmem_re;

  pulsar_sc_core #(
      .ResetPc(32'h8000_0000)
  ) u_core (
      .clk_i(clk),
      .rst_i(rst),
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
      .clk_i(clk),
      .iaddr_i(imem_addr),
      .irdata_o(imem_rdata),
      .daddr_i(dmem_addr),
      .dwstrb_i(dmem_wstrb),
      .dwdata_i(dmem_wdata),
      .drdata_o(dmem_rdata)
  );

  // dmem_re is informational (RVFI and MMIO models); this memory ignores it
  logic unused_re;
  assign unused_re = dmem_re;

  longint cycles;
  longint max_cycles;
  logic [31:0] tohost_addr;

  initial begin
    string vcdfile;
    cycles = 0;
    max_cycles = 2_000_000;
    tohost_addr = 32'h0;
    void'($value$plusargs("tohost=%h", tohost_addr));
    void'($value$plusargs("max_cycles=%d", max_cycles));
    if ($value$plusargs("vcd=%s", vcdfile)) begin
      $dumpfile(vcdfile);
      $dumpvars(0, tb_sc);
    end
    repeat (5) @(posedge clk);
    rst <= 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) begin
      cycles <= cycles + 1;
      if (cycles >= max_cycles) begin
        $display("TB_TIMEOUT cycles=%0d", cycles);
        $fatal(1);
      end
      if (dmem_wstrb != 4'b0000) begin
        if (dmem_addr == 32'h1000_0000) begin
          $write("%c", dmem_wdata[7:0]);
        end else if (dmem_addr == 32'h1000_0008) begin
          $display("TB_EXIT code=%0d cycles=%0d", dmem_wdata, cycles);
          $finish;
        end else if (tohost_addr != 32'h0 && dmem_addr == tohost_addr) begin
          if (dmem_wdata == 32'h1) $display("TOHOST_PASS cycles=%0d", cycles);
          else $display("TOHOST_FAIL testnum=%0d cycles=%0d", dmem_wdata >> 1, cycles);
          $finish;
        end
      end
    end
  end
endmodule
