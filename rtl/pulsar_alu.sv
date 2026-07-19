// Combinational ALU for all RV32I arithmetic, logic, shift and compare ops.
module pulsar_alu (
    input  logic [31:0] a_i,
    input  logic [31:0] b_i,
    input  logic [3:0]  op_i,
    output logic [31:0] y_o
);
  `include "pulsar_defs.svh"

  logic [4:0] shamt;
  assign shamt = b_i[4:0];

  always_comb begin
    unique case (op_i)
      AluAdd:  y_o = a_i + b_i;
      AluSub:  y_o = a_i - b_i;
      AluSll:  y_o = a_i << shamt;
      AluSlt:  y_o = {31'b0, $signed(a_i) < $signed(b_i)};
      AluSltu: y_o = {31'b0, a_i < b_i};
      AluXor:  y_o = a_i ^ b_i;
      AluSrl:  y_o = a_i >> shamt;
      AluSra:  y_o = $unsigned($signed(a_i) >>> shamt);
      AluOr:   y_o = a_i | b_i;
      AluAnd:  y_o = a_i & b_i;
      default: y_o = a_i + b_i;
    endcase
  end
endmodule
