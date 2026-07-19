module m2 (
    input  logic [6:0] op_i,
    output logic       hit_o
);
  assign hit_o = (op_i == p_pkg::OpLui);
endmodule
