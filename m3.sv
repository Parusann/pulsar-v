module m3 (
    input  logic [6:0] op_i,
    output logic       hit_o
);
  `include "d.svh"
  assign hit_o = (op_i == OpLuiD);
endmodule
