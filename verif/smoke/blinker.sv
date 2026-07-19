// Minimal synthesizable module used to prove the full tool flow:
// Icarus simulation, cocotb, Yosys synthesis, and nextpnr-ecp5 place-and-route.
module blinker #(
    parameter int unsigned DIV = 4
) (
    input  logic clk_i,
    input  logic rst_i,
    output logic tick_o
);
  logic [$clog2(DIV)-1:0] cnt_q;

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      cnt_q  <= '0;
      tick_o <= 1'b0;
    end else if (cnt_q == DIV - 1) begin
      cnt_q  <= '0;
      tick_o <= ~tick_o;
    end else begin
      cnt_q <= cnt_q + 1'b1;
    end
  end
endmodule
