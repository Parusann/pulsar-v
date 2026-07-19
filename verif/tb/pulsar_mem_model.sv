// Behavioral unified instruction/data memory for simulation.
// SyncRead=0 answers combinationally (single-cycle core); SyncRead=1 registers
// reads (pipelined core, BRAM-like timing). Loads a word-hex image via
// +hex=<file>; addresses in the image are word indices relative to Base.
// Accesses outside the backing store read zero and ignore writes (the
// testbench decodes MMIO separately).
module pulsar_mem_model #(
    parameter bit SyncRead = 1'b0,
    parameter int unsigned MemWords = 65536,
    parameter logic [31:0] Base = 32'h8000_0000
) (
    input  logic        clk_i,
    input  logic [31:0] iaddr_i,
    output logic [31:0] irdata_o,
    input  logic [31:0] daddr_i,
    input  logic [3:0]  dwstrb_i,
    input  logic [31:0] dwdata_i,
    output logic [31:0] drdata_o
);
  logic [31:0] mem[MemWords];

  initial begin
    string hexfile;
    if ($value$plusargs("hex=%s", hexfile)) begin
      $readmemh(hexfile, mem);
    end
  end

  logic [31:0] iword_idx, dword_idx;
  logic i_in_range, d_in_range;
  assign iword_idx = (iaddr_i - Base) >> 2;
  assign dword_idx = (daddr_i - Base) >> 2;
  assign i_in_range = iword_idx < MemWords;
  assign d_in_range = dword_idx < MemWords;

  always_ff @(posedge clk_i) begin
    if (d_in_range) begin
      if (dwstrb_i[0]) mem[dword_idx][7:0] <= dwdata_i[7:0];
      if (dwstrb_i[1]) mem[dword_idx][15:8] <= dwdata_i[15:8];
      if (dwstrb_i[2]) mem[dword_idx][23:16] <= dwdata_i[23:16];
      if (dwstrb_i[3]) mem[dword_idx][31:24] <= dwdata_i[31:24];
    end
  end

  generate
    if (SyncRead) begin : g_sync_read
      always_ff @(posedge clk_i) begin
        irdata_o <= i_in_range ? mem[iword_idx] : 32'b0;
        drdata_o <= d_in_range ? mem[dword_idx] : 32'b0;
      end
    end else begin : g_comb_read
      assign irdata_o = i_in_range ? mem[iword_idx] : 32'b0;
      assign drdata_o = d_in_range ? mem[dword_idx] : 32'b0;
    end
  endgenerate
endmodule
