// Standalone reachability (anti-vacuity) proof: within a few cycles of
// reset, the wrapped core must be able to commit three instructions
// (rvfi_order reaches 2 on a valid, untrapped commit). This guards the
// bounded proofs against passing vacuously.
// NOTE: compiled by run_formal.sh concatenated after rvfi_macros.vh and the
// core wrapper, which supply the RVFI_* macros.

module cover_top (
    input clock
);
  reg [7:0] cycle = 8'd0;
  wire reset = cycle < 8'd2;
  always @(posedge clock) begin
    if (cycle < 8'd100) cycle <= cycle + 8'd1;
  end

  `RVFI_WIRES

  rvfi_wrapper wrapper (
      .clock(clock),
      .reset(reset),
      `RVFI_CONN
  );

  always @(posedge clock) begin
    if (!reset) cover (rvfi_valid && !rvfi_trap && rvfi_order == 64'd2);
  end
endmodule
