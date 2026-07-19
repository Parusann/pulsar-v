// Plain Icarus testbench for the tool-flow smoke test. Self-checking:
// prints SMOKE_TB_PASS when tick_o toggles with the expected period.
module smoke_tb;
  logic clk = 1'b0;
  logic rst = 1'b1;
  logic tick;
  int   t_rise;

  blinker #(.DIV(4)) dut (.clk_i(clk), .rst_i(rst), .tick_o(tick));

  always #5 clk = ~clk;

  initial begin
    repeat (2) @(posedge clk);
    rst <= 1'b0;
    @(posedge tick);
    t_rise = $time;
    @(negedge tick);
    // DIV=4 with a 10ns clock: half-period of tick is 40ns
    if ($time - t_rise != 40) begin
      $display("SMOKE_TB_FAIL half_period=%0d", $time - t_rise);
      $fatal(1);
    end
    $display("SMOKE_TB_PASS");
    $finish;
  end

  initial begin
    #10000;
    $display("SMOKE_TB_TIMEOUT");
    $fatal(1);
  end
endmodule
