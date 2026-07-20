// Pulsar-V 5-stage pipelined RV32I core: IF, ID, EX, MEM, WB.
//
// Fetch assumes a synchronous (BRAM-like) instruction memory: the address on
// imem_addr_o returns data on imem_rdata_i one cycle later. A branch target
// buffer redirects fetch at prediction time; branches, jumps, traps and mret
// resolve in EX, so a misprediction costs two cycles. Loads and stores issue
// in MEM against a synchronous data memory; load data arrives in WB.
//
// Hazard handling:
//   - full forwarding into EX from MEM (non-load results) and WB, MEM first;
//   - one-cycle load-use interlock, except stores consuming the loaded value
//     purely as store data, which take a WB-to-MEM store-data forward;
//   - two-cycle flush on misprediction, trap, mret and fence.i;
//   - a register-file write-through bypass covers the WB-to-ID distance.
//
// The instruction stream register (instr_hold) keeps the ID instruction
// stable across stall cycles without assuming the memory holds its output.
module pulsar_core #(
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

  logic stall, redirect;
  logic [31:0] redirect_pc;

  // --------------------------------------------------------------------
  // IF: issue fetch_pc to the synchronous imem; predict with the BTB
  // --------------------------------------------------------------------
  logic [31:0] fetch_pc_q;
  logic btb_hit, btb_pred_taken;
  logic [31:0] btb_target;

  logic btb_up_en, btb_up_taken, btb_up_is_jump, btb_up_kill;
  logic [31:0] btb_up_pc, btb_up_target;

  pulsar_btb #(
      .Entries(32)
  ) u_btb (
      .clk_i(clk_i),
      .rst_i(rst_i),
      .lookup_pc_i(fetch_pc_q),
      .hit_o(btb_hit),
      .pred_taken_o(btb_pred_taken),
      .target_o(btb_target),
      .up_en_i(btb_up_en),
      .up_pc_i(btb_up_pc),
      .up_taken_i(btb_up_taken),
      .up_target_i(btb_up_target),
      .up_is_jump_i(btb_up_is_jump),
      .up_kill_i(btb_up_kill)
  );

  assign imem_addr_o = fetch_pc_q;

  always_ff @(posedge clk_i) begin
    if (rst_i) fetch_pc_q <= ResetPc;
    else if (redirect) fetch_pc_q <= redirect_pc;
    else if (stall) fetch_pc_q <= fetch_pc_q;
    else if (btb_pred_taken) fetch_pc_q <= btb_target;
    else fetch_pc_q <= fetch_pc_q + 32'd4;
  end

  // --------------------------------------------------------------------
  // ID: instruction arrives; decode and read registers
  // --------------------------------------------------------------------
  logic d_valid_q;
  logic [31:0] d_pc_q;
  logic d_pred_taken_q, d_pred_hit_q;
  logic [31:0] d_pred_target_q;

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      d_valid_q <= 1'b0;
      d_pc_q <= ResetPc;
      d_pred_taken_q <= 1'b0;
      d_pred_hit_q <= 1'b0;
      d_pred_target_q <= 32'b0;
    end else if (redirect) begin
      d_valid_q <= 1'b0;  // kill the in-flight fetch
    end else if (!stall) begin
      d_valid_q <= 1'b1;
      d_pc_q <= fetch_pc_q;
      d_pred_taken_q <= btb_pred_taken;
      d_pred_hit_q <= btb_hit;
      d_pred_target_q <= btb_target;
    end
  end

  // Keep the ID instruction stable during stalls without assuming the
  // memory holds rdata
  logic instr_hold_valid_q;
  logic [31:0] instr_hold_q;
  logic [31:0] id_instr;

  always_ff @(posedge clk_i) begin
    if (rst_i || redirect || !stall) begin
      instr_hold_valid_q <= 1'b0;
    end else if (stall && !instr_hold_valid_q) begin
      instr_hold_valid_q <= 1'b1;
      instr_hold_q <= imem_rdata_i;
    end
  end
  assign id_instr = instr_hold_valid_q ? instr_hold_q : imem_rdata_i;

  logic [4:0] id_rd, id_rs1, id_rs2;
  logic [31:0] id_imm;
  logic id_uses_rs1, id_uses_rs2, id_uses_rs2_ex, id_writes_rd;
  logic [3:0] id_alu_op;
  logic [1:0] id_alu_a_sel;
  logic id_alu_b_imm;
  logic id_is_branch;
  logic [2:0] id_branch_fn;
  logic id_is_jal, id_is_jalr, id_is_load, id_is_store;
  logic [2:0] id_mem_fn;
  logic id_is_csr;
  logic [1:0] id_csr_op;
  logic id_csr_use_imm, id_csr_wen;
  logic [1:0] id_wb_sel;
  logic id_is_ecall, id_is_ebreak, id_is_mret, id_is_fence_i;
  logic id_dec_illegal;

  pulsar_decoder u_decoder (
      .instr_i(id_instr),
      .rd_o(id_rd),
      .rs1_o(id_rs1),
      .rs2_o(id_rs2),
      .imm_o(id_imm),
      .uses_rs1_o(id_uses_rs1),
      .uses_rs2_o(id_uses_rs2),
      .uses_rs2_ex_o(id_uses_rs2_ex),
      .writes_rd_o(id_writes_rd),
      .alu_op_o(id_alu_op),
      .alu_a_sel_o(id_alu_a_sel),
      .alu_b_imm_o(id_alu_b_imm),
      .is_branch_o(id_is_branch),
      .branch_fn_o(id_branch_fn),
      .is_jal_o(id_is_jal),
      .is_jalr_o(id_is_jalr),
      .is_load_o(id_is_load),
      .is_store_o(id_is_store),
      .mem_fn_o(id_mem_fn),
      .is_csr_o(id_is_csr),
      .csr_op_o(id_csr_op),
      .csr_use_imm_o(id_csr_use_imm),
      .csr_wen_o(id_csr_wen),
      .wb_sel_o(id_wb_sel),
      .is_ecall_o(id_is_ecall),
      .is_ebreak_o(id_is_ebreak),
      .is_mret_o(id_is_mret),
      .is_fence_i_o(id_is_fence_i),
      .illegal_o(id_dec_illegal)
  );

  logic [31:0] rf_rdata1, rf_rdata2, wb_value;
  logic wb_we;
  logic [4:0] w_rd_q;

  pulsar_regfile #(
      .WriteBypass(1'b1)
  ) u_regfile (
      .clk_i(clk_i),
      .we_i(wb_we),
      .waddr_i(w_rd_q),
      .wdata_i(wb_value),
      .raddr1_i(id_rs1),
      .rdata1_o(rf_rdata1),
      .raddr2_i(id_rs2),
      .rdata2_o(rf_rdata2)
  );

  // --------------------------------------------------------------------
  // EX pipeline registers
  // --------------------------------------------------------------------
  logic e_valid_q;
  logic [31:0] e_pc_q, e_instr_q, e_imm_q, e_rs1_val_q, e_rs2_val_q;
  logic [4:0] e_rd_q, e_rs1_q, e_rs2_q;
  logic e_uses_rs1_q, e_uses_rs2_q, e_writes_rd_q;
  logic [3:0] e_alu_op_q;
  logic [1:0] e_alu_a_sel_q;
  logic e_alu_b_imm_q;
  logic e_is_branch_q;
  logic [2:0] e_branch_fn_q;
  logic e_is_jal_q, e_is_jalr_q, e_is_load_q, e_is_store_q;
  logic [2:0] e_mem_fn_q;
  logic e_is_csr_q;
  logic [1:0] e_csr_op_q;
  logic e_csr_use_imm_q, e_csr_wen_q;
  logic [1:0] e_wb_sel_q;
  logic e_is_ecall_q, e_is_ebreak_q, e_is_mret_q, e_is_fence_i_q;
  logic e_dec_illegal_q;
  logic e_pred_taken_q, e_pred_hit_q;
  logic [31:0] e_pred_target_q;

  always_ff @(posedge clk_i) begin
    if (rst_i || redirect || stall) begin
      e_valid_q <= 1'b0;
    end else begin
      e_valid_q <= d_valid_q;
    end
    if (!stall) begin
      e_pc_q <= d_pc_q;
      e_instr_q <= id_instr;
      e_imm_q <= id_imm;
      e_rs1_val_q <= rf_rdata1;
      e_rs2_val_q <= rf_rdata2;
      e_rd_q <= id_rd;
      e_rs1_q <= id_rs1;
      e_rs2_q <= id_rs2;
      e_uses_rs1_q <= id_uses_rs1;
      e_uses_rs2_q <= id_uses_rs2;
      e_writes_rd_q <= id_writes_rd;
      e_alu_op_q <= id_alu_op;
      e_alu_a_sel_q <= id_alu_a_sel;
      e_alu_b_imm_q <= id_alu_b_imm;
      e_is_branch_q <= id_is_branch;
      e_branch_fn_q <= id_branch_fn;
      e_is_jal_q <= id_is_jal;
      e_is_jalr_q <= id_is_jalr;
      e_is_load_q <= id_is_load;
      e_is_store_q <= id_is_store;
      e_mem_fn_q <= id_mem_fn;
      e_is_csr_q <= id_is_csr;
      e_csr_op_q <= id_csr_op;
      e_csr_use_imm_q <= id_csr_use_imm;
      e_csr_wen_q <= id_csr_wen;
      e_wb_sel_q <= id_wb_sel;
      e_is_ecall_q <= id_is_ecall;
      e_is_ebreak_q <= id_is_ebreak;
      e_is_mret_q <= id_is_mret;
      e_is_fence_i_q <= id_is_fence_i;
      e_dec_illegal_q <= id_dec_illegal;
      e_pred_taken_q <= d_pred_taken_q;
      e_pred_hit_q <= d_pred_hit_q;
      e_pred_target_q <= d_pred_target_q;
    end
  end

  // --------------------------------------------------------------------
  // MEM/WB state declared early (forwarding sources)
  // --------------------------------------------------------------------
  logic m_valid_q, m_trap_q;
  logic [4:0] m_rd_q, m_rs2_q;
  logic m_writes_rd_q, m_is_load_q, m_is_store_q;
  logic [2:0] m_mem_fn_q;
  logic [31:0] m_addr_q, m_result_q, m_store_data_q;

  logic w_valid_q, w_trap_q;
  logic w_writes_rd_q, w_is_load_q;
  logic [2:0] w_mem_fn_q;
  logic [1:0] w_byte_off_q;
  logic [31:0] w_result_q;

  // --------------------------------------------------------------------
  // Hazard unit
  // --------------------------------------------------------------------
  logic [1:0] fwd_a_sel, fwd_b_sel;
  logic fwd_store;

  pulsar_hazard u_hazard (
      .id_rs1_i(id_rs1),
      .id_uses_rs1_i(id_uses_rs1 && d_valid_q),
      .id_rs2_i(id_rs2),
      .id_uses_rs2_ex_i(id_uses_rs2_ex && d_valid_q),
      .ex_is_load_i(e_is_load_q && e_valid_q),
      .ex_rd_i(e_rd_q),
      .ex_rs1_i(e_rs1_q),
      .ex_rs2_i(e_rs2_q),
      .mem_writes_rd_i(m_writes_rd_q && m_valid_q),
      .mem_is_load_i(m_is_load_q),
      .mem_rd_i(m_rd_q),
      .mem_is_store_i(m_is_store_q && m_valid_q),
      .mem_rs2_i(m_rs2_q),
      .wb_writes_rd_i(w_writes_rd_q && w_valid_q),
      .wb_rd_i(w_rd_q),
      .fwd_a_sel_o(fwd_a_sel),
      .fwd_b_sel_o(fwd_b_sel),
      .fwd_store_o(fwd_store),
      .stall_o(stall)
  );

  // --------------------------------------------------------------------
  // EX: forward, execute, resolve control flow, take traps
  // --------------------------------------------------------------------
  logic [31:0] a_fwd, b_fwd;
  always_comb begin
    unique case (fwd_a_sel)
      2'b01:   a_fwd = m_result_q;
      2'b10:   a_fwd = wb_value;
      default: a_fwd = e_rs1_val_q;
    endcase
  end
  always_comb begin
    unique case (fwd_b_sel)
      2'b01:   b_fwd = m_result_q;
      2'b10:   b_fwd = wb_value;
      default: b_fwd = e_rs2_val_q;
    endcase
  end

  logic [31:0] alu_a, alu_b, alu_y;
  always_comb begin
    unique case (e_alu_a_sel_q)
      ASelPc:   alu_a = e_pc_q;
      ASelZero: alu_a = 32'b0;
      default:  alu_a = a_fwd;
    endcase
  end
  assign alu_b = e_alu_b_imm_q ? e_imm_q : b_fwd;

  pulsar_alu u_alu (
      .a_i(alu_a),
      .b_i(alu_b),
      .op_i(e_alu_op_q),
      .y_o(alu_y)
  );

  logic branch_taken;
  always_comb begin
    unique case (e_branch_fn_q)
      BrEq:    branch_taken = a_fwd == b_fwd;
      BrNe:    branch_taken = a_fwd != b_fwd;
      BrLt:    branch_taken = $signed(a_fwd) < $signed(b_fwd);
      BrGe:    branch_taken = $signed(a_fwd) >= $signed(b_fwd);
      BrLtu:   branch_taken = a_fwd < b_fwd;
      BrGeu:   branch_taken = a_fwd >= b_fwd;
      default: branch_taken = 1'b0;
    endcase
  end

  logic is_cf, cf_taken;
  logic [31:0] cf_target, e_pc_plus4;
  assign is_cf = e_is_branch_q || e_is_jal_q || e_is_jalr_q;
  assign cf_taken = e_is_jal_q || e_is_jalr_q || (e_is_branch_q && branch_taken);
  assign cf_target = e_is_jalr_q ? (alu_y & 32'hffff_fffe) : alu_y;
  assign e_pc_plus4 = e_pc_q + 32'd4;

  // Exceptions
  logic target_misaligned, load_misaligned, store_misaligned;
  assign target_misaligned = cf_taken && (cf_target[1:0] != 2'b00);
  assign load_misaligned = e_is_load_q &&
      ((e_mem_fn_q[1:0] == 2'b01 && alu_y[0]) ||
       (e_mem_fn_q[1:0] == 2'b10 && alu_y[1:0] != 2'b00));
  assign store_misaligned = e_is_store_q &&
      ((e_mem_fn_q[1:0] == 2'b01 && alu_y[0]) ||
       (e_mem_fn_q[1:0] == 2'b10 && alu_y[1:0] != 2'b00));

  logic csr_illegal;
  logic illegal;
  assign illegal = e_dec_illegal_q || csr_illegal;

  logic trap;
  logic [4:0] trap_cause;
  logic [31:0] trap_tval;
  assign trap = e_valid_q && (illegal || e_is_ecall_q || e_is_ebreak_q ||
                              target_misaligned || load_misaligned || store_misaligned);

  always_comb begin
    if (illegal) begin
      trap_cause = CauseIllegal;
      trap_tval = e_instr_q;
    end else if (e_is_ecall_q) begin
      trap_cause = CauseEcallM;
      trap_tval = 32'b0;
    end else if (e_is_ebreak_q) begin
      trap_cause = CauseBreakpoint;
      trap_tval = e_pc_q;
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
  assign csr_wdata = e_csr_use_imm_q ? e_imm_q : a_fwd;

  logic mispredict;

  pulsar_csr u_csr (
      .clk_i(clk_i),
      .rst_i(rst_i),
      .en_i(e_is_csr_q && e_valid_q),
      .addr_i(e_instr_q[31:20]),
      .op_i(e_csr_op_q),
      .wen_i(e_csr_wen_q),
      .wdata_i(csr_wdata),
      .rdata_o(csr_rdata),
      .illegal_o(csr_illegal),
      .trap_i(trap),
      .cause_i(trap_cause),
      .epc_i(e_pc_q),
      .tval_i(trap_tval),
      .mret_i(e_is_mret_q && e_valid_q && !trap),
      .mtvec_o(mtvec),
      .mepc_o(mepc),
      .instret_adj_i({1'b0, m_valid_q} + {1'b0, w_valid_q}),
      .instret_i(w_valid_q),
      // a stall coinciding with a trap redirect is not a real interlock cycle
      .ldstall_i(stall && !redirect),
      .flush_i(mispredict),
      .cf_i(e_valid_q && is_cf && !trap),
      .cftaken_i(e_valid_q && cf_taken && !trap),
      .br_i(e_valid_q && e_is_branch_q && !trap),
      .brtaken_i(e_valid_q && e_is_branch_q && branch_taken && !trap),
      .btbhit_i(e_valid_q && is_cf && !trap && e_pred_hit_q),
      .btbright_i(e_valid_q && is_cf && !trap && !mispredict)
  );

  // Control-flow resolution
  logic pred_wrong_target, pred_wrong_dir, stale_pred;
  assign pred_wrong_target = cf_taken &&
      (!e_pred_taken_q || (e_pred_target_q != cf_target));
  assign pred_wrong_dir = !cf_taken && e_pred_taken_q;
  assign stale_pred = !is_cf && e_pred_taken_q;

  assign mispredict = e_valid_q && !trap && is_cf && (pred_wrong_target || pred_wrong_dir);

  always_comb begin
    redirect = 1'b0;
    redirect_pc = 32'b0;
    if (trap) begin
      redirect = 1'b1;
      redirect_pc = mtvec;
    end else if (e_valid_q && e_is_mret_q) begin
      redirect = 1'b1;
      redirect_pc = mepc;
    end else if (e_valid_q && e_is_fence_i_q) begin
      redirect = 1'b1;
      redirect_pc = e_pc_plus4;
    end else if (mispredict) begin
      redirect = 1'b1;
      redirect_pc = cf_taken ? cf_target : e_pc_plus4;
    end else if (e_valid_q && stale_pred) begin
      redirect = 1'b1;
      redirect_pc = e_pc_plus4;
    end
  end

  // BTB maintenance
  assign btb_up_en = e_valid_q && !trap && is_cf;
  assign btb_up_pc = e_pc_q;
  assign btb_up_taken = cf_taken;
  assign btb_up_target = cf_target;
  assign btb_up_is_jump = e_is_jal_q || e_is_jalr_q;
  assign btb_up_kill = e_valid_q && !trap && !is_cf && e_pred_taken_q;

  // Result produced in EX (ALU, link address, or CSR read)
  logic [31:0] ex_result;
  always_comb begin
    unique case (e_wb_sel_q)
      WbPc4:   ex_result = e_pc_plus4;
      WbCsr:   ex_result = csr_rdata;
      default: ex_result = alu_y;
    endcase
  end

  // --------------------------------------------------------------------
  // MEM pipeline registers and data memory access
  // --------------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      m_valid_q <= 1'b0;
      m_trap_q <= 1'b0;
    end else begin
      m_valid_q <= e_valid_q && !trap;
      m_trap_q <= trap;
    end
    m_rd_q <= e_rd_q;
    m_rs2_q <= e_rs2_q;
    m_writes_rd_q <= e_writes_rd_q;
    m_is_load_q <= e_is_load_q;
    m_is_store_q <= e_is_store_q;
    m_mem_fn_q <= e_mem_fn_q;
    m_addr_q <= alu_y;
    m_result_q <= ex_result;
    m_store_data_q <= b_fwd;
  end

  logic [1:0] m_byte_off;
  logic [31:0] store_data;
  assign m_byte_off = m_addr_q[1:0];
  assign store_data = fwd_store ? wb_value : m_store_data_q;

  assign dmem_addr_o = {m_addr_q[31:2], 2'b00};
  assign dmem_re_o = m_valid_q && m_is_load_q;

  always_comb begin
    dmem_wstrb_o = 4'b0000;
    dmem_wdata_o = store_data;
    if (m_valid_q && m_is_store_q) begin
      unique case (m_mem_fn_q[1:0])
        2'b00: begin
          dmem_wstrb_o = 4'b0001 << m_byte_off;
          dmem_wdata_o = {4{store_data[7:0]}};
        end
        2'b01: begin
          dmem_wstrb_o = m_byte_off[1] ? 4'b1100 : 4'b0011;
          dmem_wdata_o = {2{store_data[15:0]}};
        end
        default: begin
          dmem_wstrb_o = 4'b1111;
          dmem_wdata_o = store_data;
        end
      endcase
    end
  end

  // --------------------------------------------------------------------
  // WB: load extraction and register write
  // --------------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      w_valid_q <= 1'b0;
      w_trap_q <= 1'b0;
    end else begin
      w_valid_q <= m_valid_q;
      w_trap_q <= m_trap_q;
    end
    w_rd_q <= m_rd_q;
    w_writes_rd_q <= m_writes_rd_q;
    w_is_load_q <= m_is_load_q;
    w_mem_fn_q <= m_mem_fn_q;
    w_byte_off_q <= m_byte_off;
    w_result_q <= m_result_q;
  end

  logic [31:0] load_shifted;
  logic [7:0] load_byte;
  logic [15:0] load_half;
  logic [31:0] load_val;
  assign load_shifted = dmem_rdata_i >> {w_byte_off_q, 3'b000};
  assign load_byte = load_shifted[7:0];
  assign load_half = w_byte_off_q[1] ? dmem_rdata_i[31:16] : dmem_rdata_i[15:0];

  always_comb begin
    unique case (w_mem_fn_q)
      3'b000:  load_val = {{24{load_byte[7]}}, load_byte};
      3'b001:  load_val = {{16{load_half[15]}}, load_half};
      3'b100:  load_val = {24'b0, load_byte};
      3'b101:  load_val = {16'b0, load_half};
      default: load_val = dmem_rdata_i;
    endcase
  end

  assign wb_value = w_is_load_q ? load_val : w_result_q;
  assign wb_we = w_valid_q && w_writes_rd_q;

  // w_trap_q and the uses_rs flags feed the RVFI trace when RISCV_FORMAL is
  // defined; load_shifted upper bits fall away in the byte extraction.
  logic unused_pipe;
  assign unused_pipe = ^{e_uses_rs1_q, e_uses_rs2_q, load_shifted[31:8], w_trap_q};

`ifdef RISCV_FORMAL
  // Committed-instruction trace, carried EX -> MEM -> WB alongside the
  // architectural pipeline and published at commit time.
  logic [31:0] e_next_pc;
  always_comb begin
    if (trap) e_next_pc = mtvec;
    else if (e_is_mret_q) e_next_pc = mepc;
    else if (cf_taken) e_next_pc = cf_target;
    else e_next_pc = e_pc_plus4;
  end

  logic [31:0] m_rvfi_pc_q, m_rvfi_next_pc_q, m_rvfi_insn_q;
  logic [4:0] m_rvfi_rs1_q, m_rvfi_rs2_q;
  logic [31:0] m_rvfi_rs1_val_q, m_rvfi_rs2_val_q;
  logic [3:0] m_rvfi_rmask_q;

  always_ff @(posedge clk_i) begin
    m_rvfi_pc_q <= e_pc_q;
    m_rvfi_next_pc_q <= e_next_pc;
    m_rvfi_insn_q <= e_instr_q;
    m_rvfi_rs1_q <= e_uses_rs1_q ? e_rs1_q : 5'd0;
    m_rvfi_rs2_q <= e_uses_rs2_q ? e_rs2_q : 5'd0;
    m_rvfi_rs1_val_q <= e_uses_rs1_q ? a_fwd : 32'b0;
    m_rvfi_rs2_val_q <= e_uses_rs2_q ? b_fwd : 32'b0;
    if (e_is_load_q && !trap) begin
      unique case (e_mem_fn_q[1:0])
        2'b00:   m_rvfi_rmask_q <= 4'b0001 << alu_y[1:0];
        2'b01:   m_rvfi_rmask_q <= alu_y[1] ? 4'b1100 : 4'b0011;
        default: m_rvfi_rmask_q <= 4'b1111;
      endcase
    end else begin
      m_rvfi_rmask_q <= 4'b0000;
    end
  end

  logic [31:0] w_rvfi_pc_q, w_rvfi_next_pc_q, w_rvfi_insn_q;
  logic [4:0] w_rvfi_rs1_q, w_rvfi_rs2_q;
  logic [31:0] w_rvfi_rs1_val_q, w_rvfi_rs2_val_q;
  logic [3:0] w_rvfi_rmask_q, w_rvfi_wmask_q;
  logic [31:0] w_rvfi_mem_addr_q, w_rvfi_mem_wdata_q;

  logic rvfi_store_rs2_fwd;
  assign rvfi_store_rs2_fwd = m_is_store_q && (m_valid_q || m_trap_q) && wb_we &&
      (w_rd_q != 5'd0) && (w_rd_q == m_rs2_q);

  always_ff @(posedge clk_i) begin
    w_rvfi_pc_q <= m_rvfi_pc_q;
    w_rvfi_next_pc_q <= m_rvfi_next_pc_q;
    w_rvfi_insn_q <= m_rvfi_insn_q;
    w_rvfi_rs1_q <= m_rvfi_rs1_q;
    w_rvfi_rs2_q <= m_rvfi_rs2_q;
    w_rvfi_rs1_val_q <= m_rvfi_rs1_val_q;
    // A store whose data arrives through the WB-to-MEM forward consumed a
    // newer rs2 than the EX-time capture; report the value actually used.
    // This applies to trapped stores too (their fwd_store is gated off in
    // the datapath, but the architectural rs2 read is still the WB value).
    w_rvfi_rs2_val_q <= rvfi_store_rs2_fwd ? wb_value : m_rvfi_rs2_val_q;
    w_rvfi_rmask_q <= m_rvfi_rmask_q;
    w_rvfi_wmask_q <= dmem_wstrb_o;
    w_rvfi_mem_addr_q <= (m_valid_q && (m_is_load_q || m_is_store_q))
        ? {m_addr_q[31:2], 2'b00} : 32'b0;
    w_rvfi_mem_wdata_q <= dmem_wdata_o;
  end

  logic intr_pending_q;

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      rvfi_valid <= 1'b0;
      rvfi_order <= 64'b0;
      intr_pending_q <= 1'b0;
    end else begin
      rvfi_valid <= w_valid_q || w_trap_q;
      rvfi_order <= rvfi_order + {63'b0, rvfi_valid};
      if (w_trap_q) intr_pending_q <= 1'b1;
      else if (w_valid_q) intr_pending_q <= 1'b0;
    end
    rvfi_insn <= w_rvfi_insn_q;
    rvfi_trap <= w_trap_q;
    rvfi_halt <= 1'b0;
    rvfi_intr <= intr_pending_q && !w_trap_q;
    rvfi_mode <= 2'd3;
    rvfi_ixl <= 2'd1;
    rvfi_rs1_addr <= w_rvfi_rs1_q;
    rvfi_rs2_addr <= w_rvfi_rs2_q;
    rvfi_rs1_rdata <= w_rvfi_rs1_val_q;
    rvfi_rs2_rdata <= w_rvfi_rs2_val_q;
    rvfi_rd_addr <= (wb_we && w_rd_q != 5'd0) ? w_rd_q : 5'd0;
    rvfi_rd_wdata <= (wb_we && w_rd_q != 5'd0) ? wb_value : 32'b0;
    rvfi_pc_rdata <= w_rvfi_pc_q;
    rvfi_pc_wdata <= w_rvfi_next_pc_q;
    rvfi_mem_addr <= w_rvfi_mem_addr_q;
    rvfi_mem_rmask <= w_valid_q ? w_rvfi_rmask_q : 4'b0000;
    rvfi_mem_wmask <= w_valid_q ? w_rvfi_wmask_q : 4'b0000;
    rvfi_mem_rdata <= dmem_rdata_i;
    rvfi_mem_wdata <= w_rvfi_mem_wdata_q;
  end
`endif
endmodule
