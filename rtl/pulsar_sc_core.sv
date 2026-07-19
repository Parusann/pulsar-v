// Pulsar-V single-cycle RV32I core.
//
// Every instruction fetches, executes, accesses memory and writes back in one
// cycle, so both memories must answer combinationally: imem_rdata_i reflects
// imem_addr_o within the cycle, and dmem_rdata_i reflects dmem_addr_o within
// the cycle. CPI is exactly 1 by construction; the price is a critical path
// that chains fetch, decode, ALU, memory and writeback, which is the whole
// motivation for the pipelined sibling core.
//
// Memory interface: word-oriented. dmem_addr_o is word-aligned; stores drive
// pre-shifted bytes on dmem_wdata_o qualified by dmem_wstrb_o, loads extract
// bytes from the full word on dmem_rdata_i. A store never asserts wstrb in a
// trapping cycle.
module pulsar_sc_core #(
    parameter logic [31:0] ResetPc = 32'h8000_0000
) (
    input  logic        clk_i,
    input  logic        rst_i,

    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,

    output logic [31:0] dmem_addr_o,
    output logic        dmem_re_o,
    output logic [3:0]  dmem_wstrb_o,
    output logic [31:0] dmem_wdata_o,
    input  logic [31:0] dmem_rdata_i
`ifdef RISCV_FORMAL
    ,
    output logic        rvfi_valid,
    output logic [63:0] rvfi_order,
    output logic [31:0] rvfi_insn,
    output logic        rvfi_trap,
    output logic        rvfi_halt,
    output logic        rvfi_intr,
    output logic [1:0]  rvfi_mode,
    output logic [1:0]  rvfi_ixl,
    output logic [4:0]  rvfi_rs1_addr,
    output logic [4:0]  rvfi_rs2_addr,
    output logic [31:0] rvfi_rs1_rdata,
    output logic [31:0] rvfi_rs2_rdata,
    output logic [4:0]  rvfi_rd_addr,
    output logic [31:0] rvfi_rd_wdata,
    output logic [31:0] rvfi_pc_rdata,
    output logic [31:0] rvfi_pc_wdata,
    output logic [31:0] rvfi_mem_addr,
    output logic [3:0]  rvfi_mem_rmask,
    output logic [3:0]  rvfi_mem_wmask,
    output logic [31:0] rvfi_mem_rdata,
    output logic [31:0] rvfi_mem_wdata
`endif
);
  `include "pulsar_defs.svh"

  // Fetch
  logic [31:0] pc_q;
  logic [31:0] pc_plus4;
  logic [31:0] instr;

  assign imem_addr_o = pc_q;
  assign instr = imem_rdata_i;
  assign pc_plus4 = pc_q + 32'd4;

  // Decode
  logic [4:0] rd, rs1, rs2;
  logic [31:0] imm;
  logic uses_rs1, uses_rs2, uses_rs2_ex, writes_rd;
  logic [3:0] alu_op;
  logic [1:0] alu_a_sel;
  logic alu_b_imm;
  logic is_branch;
  logic [2:0] branch_fn;
  logic is_jal, is_jalr, is_load, is_store;
  logic [2:0] mem_fn;
  logic is_csr;
  logic [1:0] csr_op;
  logic csr_use_imm, csr_wen;
  logic [1:0] wb_sel;
  logic is_ecall, is_ebreak, is_mret, is_fence_i;
  logic dec_illegal;

  pulsar_decoder u_decoder (
      .instr_i(instr),
      .rd_o(rd),
      .rs1_o(rs1),
      .rs2_o(rs2),
      .imm_o(imm),
      .uses_rs1_o(uses_rs1),
      .uses_rs2_o(uses_rs2),
      .uses_rs2_ex_o(uses_rs2_ex),
      .writes_rd_o(writes_rd),
      .alu_op_o(alu_op),
      .alu_a_sel_o(alu_a_sel),
      .alu_b_imm_o(alu_b_imm),
      .is_branch_o(is_branch),
      .branch_fn_o(branch_fn),
      .is_jal_o(is_jal),
      .is_jalr_o(is_jalr),
      .is_load_o(is_load),
      .is_store_o(is_store),
      .mem_fn_o(mem_fn),
      .is_csr_o(is_csr),
      .csr_op_o(csr_op),
      .csr_use_imm_o(csr_use_imm),
      .csr_wen_o(csr_wen),
      .wb_sel_o(wb_sel),
      .is_ecall_o(is_ecall),
      .is_ebreak_o(is_ebreak),
      .is_mret_o(is_mret),
      .is_fence_i_o(is_fence_i),
      .illegal_o(dec_illegal)
  );

  // Register file
  logic [31:0] rs1_val, rs2_val, wb_val;
  logic rf_we;

  pulsar_regfile #(
      .WriteBypass(1'b0)
  ) u_regfile (
      .clk_i(clk_i),
      .we_i(rf_we),
      .waddr_i(rd),
      .wdata_i(wb_val),
      .raddr1_i(rs1),
      .rdata1_o(rs1_val),
      .raddr2_i(rs2),
      .rdata2_o(rs2_val)
  );

  // Execute
  logic [31:0] alu_a, alu_b, alu_y;

  always_comb begin
    unique case (alu_a_sel)
      ASelPc:   alu_a = pc_q;
      ASelZero: alu_a = 32'b0;
      default:  alu_a = rs1_val;
    endcase
  end
  assign alu_b = alu_b_imm ? imm : rs2_val;

  pulsar_alu u_alu (
      .a_i(alu_a),
      .b_i(alu_b),
      .op_i(alu_op),
      .y_o(alu_y)
  );

  logic branch_taken;
  always_comb begin
    unique case (branch_fn)
      BrEq:    branch_taken = rs1_val == rs2_val;
      BrNe:    branch_taken = rs1_val != rs2_val;
      BrLt:    branch_taken = $signed(rs1_val) < $signed(rs2_val);
      BrGe:    branch_taken = $signed(rs1_val) >= $signed(rs2_val);
      BrLtu:   branch_taken = rs1_val < rs2_val;
      BrGeu:   branch_taken = rs1_val >= rs2_val;
      default: branch_taken = 1'b0;
    endcase
  end

  logic cf_taken;
  logic [31:0] cf_target;
  assign cf_taken = is_jal || is_jalr || (is_branch && branch_taken);
  assign cf_target = is_jalr ? (alu_y & 32'hffff_fffe) : alu_y;

  // Exceptions
  logic target_misaligned, load_misaligned, store_misaligned;
  assign target_misaligned = cf_taken && (cf_target[1:0] != 2'b00);
  assign load_misaligned = is_load &&
      ((mem_fn[1:0] == 2'b01 && alu_y[0]) || (mem_fn[1:0] == 2'b10 && alu_y[1:0] != 2'b00));
  assign store_misaligned = is_store &&
      ((mem_fn[1:0] == 2'b01 && alu_y[0]) || (mem_fn[1:0] == 2'b10 && alu_y[1:0] != 2'b00));

  logic csr_illegal;
  logic illegal;
  assign illegal = dec_illegal || csr_illegal;

  logic trap;
  logic [4:0] trap_cause;
  logic [31:0] trap_tval;
  assign trap = illegal || is_ecall || is_ebreak || target_misaligned || load_misaligned ||
      store_misaligned;

  always_comb begin
    if (illegal) begin
      trap_cause = CauseIllegal;
      trap_tval = instr;
    end else if (is_ecall) begin
      trap_cause = CauseEcallM;
      trap_tval = 32'b0;
    end else if (is_ebreak) begin
      trap_cause = CauseBreakpoint;
      trap_tval = pc_q;
    end else if (target_misaligned) begin
      trap_cause = CauseMisalignedFetch;
      trap_tval = cf_target;
    end else if (load_misaligned) begin
      trap_cause = CauseMisalignedLoad;
      trap_tval = alu_y;
    end else begin
      trap_cause = CauseMisalignedStore;
      trap_tval = alu_y;
    end
  end

  // CSR file
  logic [31:0] csr_rdata, csr_wdata, mtvec, mepc;
  assign csr_wdata = csr_use_imm ? imm : rs1_val;

  logic retire;
  assign retire = !trap;

  pulsar_csr u_csr (
      .clk_i(clk_i),
      .rst_i(rst_i),
      .en_i(is_csr),
      .addr_i(instr[31:20]),
      .op_i(csr_op),
      .wen_i(csr_wen),
      .wdata_i(csr_wdata),
      .rdata_o(csr_rdata),
      .illegal_o(csr_illegal),
      .trap_i(trap),
      .cause_i(trap_cause),
      .epc_i(pc_q),
      .tval_i(trap_tval),
      .mret_i(is_mret && !trap),
      .mtvec_o(mtvec),
      .mepc_o(mepc),
      .instret_adj_i(2'b00),
      .instret_i(retire),
      .ldstall_i(1'b0),
      .flush_i(1'b0),
      .cf_i((is_branch || is_jal || is_jalr) && retire),
      .cftaken_i(cf_taken && retire),
      .br_i(is_branch && retire),
      .brtaken_i(is_branch && branch_taken && retire),
      .btbhit_i(1'b0),
      .btbright_i(1'b0)
  );

  // Data memory
  logic [1:0] byte_off;
  assign byte_off = alu_y[1:0];
  assign dmem_addr_o = {alu_y[31:2], 2'b00};
  assign dmem_re_o = is_load && !trap;

  always_comb begin
    dmem_wstrb_o = 4'b0000;
    dmem_wdata_o = rs2_val;
    if (is_store && !trap) begin
      unique case (mem_fn[1:0])
        2'b00: begin
          dmem_wstrb_o = 4'b0001 << byte_off;
          dmem_wdata_o = {4{rs2_val[7:0]}};
        end
        2'b01: begin
          dmem_wstrb_o = byte_off[1] ? 4'b1100 : 4'b0011;
          dmem_wdata_o = {2{rs2_val[15:0]}};
        end
        default: begin
          dmem_wstrb_o = 4'b1111;
          dmem_wdata_o = rs2_val;
        end
      endcase
    end
  end

  logic [31:0] load_val;
  logic [31:0] load_shifted;
  logic [7:0] load_byte;
  logic [15:0] load_half;
  assign load_shifted = dmem_rdata_i >> {byte_off, 3'b000};
  assign load_byte = load_shifted[7:0];
  assign load_half = byte_off[1] ? dmem_rdata_i[31:16] : dmem_rdata_i[15:0];

  always_comb begin
    unique case (mem_fn)
      3'b000:  load_val = {{24{load_byte[7]}}, load_byte};
      3'b001:  load_val = {{16{load_half[15]}}, load_half};
      3'b100:  load_val = {24'b0, load_byte};
      3'b101:  load_val = {16'b0, load_half};
      default: load_val = dmem_rdata_i;
    endcase
  end

  // Writeback
  always_comb begin
    unique case (wb_sel)
      WbLoad:  wb_val = load_val;
      WbPc4:   wb_val = pc_plus4;
      WbCsr:   wb_val = csr_rdata;
      default: wb_val = alu_y;
    endcase
  end
  assign rf_we = writes_rd && !trap;

  // Next PC
  logic [31:0] next_pc;
  always_comb begin
    if (trap) next_pc = mtvec;
    else if (is_mret) next_pc = mepc;
    else if (cf_taken) next_pc = cf_target;
    else next_pc = pc_plus4;
  end

  always_ff @(posedge clk_i) begin
    if (rst_i) pc_q <= ResetPc;
    else pc_q <= next_pc;
  end

  // Decoder outputs consumed only by the pipelined core (hazard timing) or by
  // the RVFI trace when RISCV_FORMAL is defined; fence.i is a no-op here
  // because instruction and data share one memory with no caches in between.
  logic unused_dec;
  assign unused_dec = ^{uses_rs1, uses_rs2, uses_rs2_ex, is_fence_i, load_shifted[31:8]};

`ifdef RISCV_FORMAL
  logic intr_pending_q;

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      rvfi_valid <= 1'b0;
      rvfi_order <= 64'b0;
      intr_pending_q <= 1'b0;
    end else begin
      rvfi_valid <= 1'b1;
      rvfi_order <= rvfi_order + {63'b0, rvfi_valid};
      intr_pending_q <= trap;
    end
    rvfi_insn <= instr;
    rvfi_trap <= trap;
    rvfi_halt <= 1'b0;
    rvfi_intr <= intr_pending_q;
    rvfi_mode <= 2'd3;
    rvfi_ixl <= 2'd1;
    rvfi_rs1_addr <= uses_rs1 ? rs1 : 5'd0;
    rvfi_rs2_addr <= uses_rs2 ? rs2 : 5'd0;
    rvfi_rs1_rdata <= uses_rs1 ? rs1_val : 32'b0;
    rvfi_rs2_rdata <= uses_rs2 ? rs2_val : 32'b0;
    rvfi_rd_addr <= (rf_we && rd != 5'd0) ? rd : 5'd0;
    rvfi_rd_wdata <= (rf_we && rd != 5'd0) ? wb_val : 32'b0;
    rvfi_pc_rdata <= pc_q;
    rvfi_pc_wdata <= next_pc;
    rvfi_mem_addr <= (dmem_re_o || dmem_wstrb_o != 4'b0000) ? {alu_y[31:2], 2'b00} : 32'b0;
    rvfi_mem_wmask <= dmem_wstrb_o;
    rvfi_mem_wdata <= dmem_wdata_o;
    if (dmem_re_o) begin
      unique case (mem_fn[1:0])
        2'b00:   rvfi_mem_rmask <= 4'b0001 << byte_off;
        2'b01:   rvfi_mem_rmask <= byte_off[1] ? 4'b1100 : 4'b0011;
        default: rvfi_mem_rmask <= 4'b1111;
      endcase
    end else begin
      rvfi_mem_rmask <= 4'b0000;
    end
    rvfi_mem_rdata <= dmem_rdata_i;
  end
`endif
endmodule
