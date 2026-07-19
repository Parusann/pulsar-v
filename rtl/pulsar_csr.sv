// Machine-mode CSR file, trap state, and performance counters.
//
// Implemented: mstatus (MIE/MPIE, MPP hardwired to M), misa (RV32I, read
// only in effect), mie (plain storage; no interrupt lines exist), mtvec
// (direct mode forced), mscratch, mepc, mcause, mtval, mip (reads zero),
// mcycle(h)/minstret(h) plus their user-mode read-only shadows, the machine
// information registers (all zero), and eight custom event counters at
// 0x7c0..0x7c7. Any other address - including medeleg/mideleg, which do not
// exist without S-mode - raises an illegal-instruction exception, as does a
// write to a read-only address.
module pulsar_csr (
    input  logic        clk_i,
    input  logic        rst_i,

    // CSR instruction interface (from EX)
    input  logic        en_i,
    input  logic [11:0] addr_i,
    input  logic [1:0]  op_i,
    input  logic        wen_i,
    input  logic [31:0] wdata_i,
    output logic [31:0] rdata_o,
    output logic        illegal_o,

    // Trap entry and return
    input  logic        trap_i,
    input  logic [4:0]  cause_i,
    input  logic [31:0] epc_i,
    input  logic [31:0] tval_i,
    input  logic        mret_i,
    output logic [31:0] mtvec_o,
    output logic [31:0] mepc_o,

    // Older instructions still in flight past the CSR read stage; added to
    // minstret/instret reads so software sees an architecturally exact count.
    input  logic [1:0]  instret_adj_i,

    // Event strobes
    input  logic        instret_i,
    input  logic        ldstall_i,
    input  logic        flush_i,
    input  logic        cf_i,
    input  logic        cftaken_i,
    input  logic        br_i,
    input  logic        brtaken_i,
    input  logic        btbhit_i,
    input  logic        btbright_i
);
  `include "pulsar_defs.svh"

  logic        mstatus_mie_q;
  logic        mstatus_mpie_q;
  logic [29:0] mtvec_base_q;
  logic [31:0] mscratch_q;
  logic [31:2] mepc_q;
  logic [31:0] mcause_q;
  logic [31:0] mtval_q;
  logic [31:0] mie_q;
  logic [63:0] mcycle_q;
  logic [63:0] minstret_q;
  logic [31:0] cnt_ldstall_q;
  logic [31:0] cnt_flush_q;
  logic [31:0] cnt_cf_q;
  logic [31:0] cnt_cftaken_q;
  logic [31:0] cnt_br_q;
  logic [31:0] cnt_brtaken_q;
  logic [31:0] cnt_btbhit_q;
  logic [31:0] cnt_btbright_q;

  assign mtvec_o = {mtvec_base_q, 2'b00};
  assign mepc_o = {mepc_q, 2'b00};

  // epc_i[1:0] is architecturally zero (IALIGN=32) and never stored
  logic unused_epc_lsb;
  assign unused_epc_lsb = ^epc_i[1:0];

  logic [31:0] mstatus_value;
  assign mstatus_value = {19'b0, 2'b11, 3'b0, mstatus_mpie_q, 3'b0, mstatus_mie_q, 3'b0};

  logic [63:0] instret_eff;
  assign instret_eff = minstret_q + {62'b0, instret_adj_i};

  logic known;
  always_comb begin
    known = 1'b1;
    case (addr_i)
      CsrMstatus:   rdata_o = mstatus_value;
      CsrMisa:      rdata_o = MisaValue;
      CsrMie:       rdata_o = mie_q;
      CsrMtvec:     rdata_o = {mtvec_base_q, 2'b00};
      CsrMstatush:  rdata_o = 32'b0;
      CsrMscratch:  rdata_o = mscratch_q;
      CsrMepc:      rdata_o = {mepc_q, 2'b00};
      CsrMcause:    rdata_o = mcause_q;
      CsrMtval:     rdata_o = mtval_q;
      CsrMip:       rdata_o = 32'b0;
      CsrMcycle:    rdata_o = mcycle_q[31:0];
      CsrMcycleh:   rdata_o = mcycle_q[63:32];
      CsrMinstret:  rdata_o = instret_eff[31:0];
      CsrMinstreth: rdata_o = instret_eff[63:32];
      CsrCycle:     rdata_o = mcycle_q[31:0];
      CsrCycleh:    rdata_o = mcycle_q[63:32];
      CsrInstret:   rdata_o = instret_eff[31:0];
      CsrInstreth:  rdata_o = instret_eff[63:32];
      CsrMvendorid: rdata_o = 32'b0;
      CsrMarchid:   rdata_o = 32'b0;
      CsrMimpid:    rdata_o = 32'b0;
      CsrMhartid:   rdata_o = 32'b0;
      CsrLdStall:   rdata_o = cnt_ldstall_q;
      CsrFlush:     rdata_o = cnt_flush_q;
      CsrCfRet:     rdata_o = cnt_cf_q;
      CsrCfTaken:   rdata_o = cnt_cftaken_q;
      CsrBrRet:     rdata_o = cnt_br_q;
      CsrBrTaken:   rdata_o = cnt_brtaken_q;
      CsrBtbHit:    rdata_o = cnt_btbhit_q;
      CsrBtbRight:  rdata_o = cnt_btbright_q;
      default: begin
        rdata_o = 32'b0;
        known = 1'b0;
      end
    endcase
  end

  // addr[11:10] == 2'b11 marks the architecturally read-only quarter
  assign illegal_o = en_i && (!known || (wen_i && addr_i[11:10] == 2'b11));

  logic [31:0] write_value;
  always_comb begin
    case (op_i)
      CsrOpRs: write_value = rdata_o | wdata_i;
      CsrOpRc: write_value = rdata_o & ~wdata_i;
      default: write_value = wdata_i;  // CsrOpRw
    endcase
  end

  logic do_write;
  assign do_write = en_i && wen_i && !illegal_o && !trap_i;

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      mstatus_mie_q <= 1'b0;
      mstatus_mpie_q <= 1'b0;
      mtvec_base_q <= 30'b0;
      mscratch_q <= 32'b0;
      mepc_q <= 30'b0;
      mcause_q <= 32'b0;
      mtval_q <= 32'b0;
      mie_q <= 32'b0;
      mcycle_q <= 64'b0;
      minstret_q <= 64'b0;
      cnt_ldstall_q <= 32'b0;
      cnt_flush_q <= 32'b0;
      cnt_cf_q <= 32'b0;
      cnt_cftaken_q <= 32'b0;
      cnt_br_q <= 32'b0;
      cnt_brtaken_q <= 32'b0;
      cnt_btbhit_q <= 32'b0;
      cnt_btbright_q <= 32'b0;
    end else begin
      mcycle_q <= mcycle_q + 64'd1;
      if (instret_i) minstret_q <= minstret_q + 64'd1;
      if (ldstall_i) cnt_ldstall_q <= cnt_ldstall_q + 32'd1;
      if (flush_i) cnt_flush_q <= cnt_flush_q + 32'd1;
      if (cf_i) cnt_cf_q <= cnt_cf_q + 32'd1;
      if (cftaken_i) cnt_cftaken_q <= cnt_cftaken_q + 32'd1;
      if (br_i) cnt_br_q <= cnt_br_q + 32'd1;
      if (brtaken_i) cnt_brtaken_q <= cnt_brtaken_q + 32'd1;
      if (btbhit_i) cnt_btbhit_q <= cnt_btbhit_q + 32'd1;
      if (btbright_i) cnt_btbright_q <= cnt_btbright_q + 32'd1;

      if (trap_i) begin
        mepc_q <= epc_i[31:2];
        mcause_q <= {27'b0, cause_i};
        mtval_q <= tval_i;
        mstatus_mpie_q <= mstatus_mie_q;
        mstatus_mie_q <= 1'b0;
      end else if (mret_i) begin
        mstatus_mie_q <= mstatus_mpie_q;
        mstatus_mpie_q <= 1'b1;
      end else if (do_write) begin
        case (addr_i)
          CsrMstatus: begin
            mstatus_mie_q <= write_value[3];
            mstatus_mpie_q <= write_value[7];
          end
          CsrMtvec:     mtvec_base_q <= write_value[31:2];
          CsrMscratch:  mscratch_q <= write_value;
          CsrMepc:      mepc_q <= write_value[31:2];
          CsrMcause:    mcause_q <= write_value;
          CsrMtval:     mtval_q <= write_value;
          CsrMie:       mie_q <= write_value;
          CsrMcycle:    mcycle_q[31:0] <= write_value;
          CsrMcycleh:   mcycle_q[63:32] <= write_value;
          CsrMinstret:  minstret_q[31:0] <= write_value;
          CsrMinstreth: minstret_q[63:32] <= write_value;
          CsrLdStall:   cnt_ldstall_q <= write_value;
          CsrFlush:     cnt_flush_q <= write_value;
          CsrCfRet:     cnt_cf_q <= write_value;
          CsrCfTaken:   cnt_cftaken_q <= write_value;
          CsrBrRet:     cnt_br_q <= write_value;
          CsrBrTaken:   cnt_brtaken_q <= write_value;
          CsrBtbHit:    cnt_btbhit_q <= write_value;
          CsrBtbRight:  cnt_btbright_q <= write_value;
          default: ;  // misa/mstatush/mip: writes are legal and ignored
        endcase
      end
    end
  end
endmodule
