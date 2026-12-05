// Simulation-only view of the pipeline and its existing retirement interface.
module lab_top (
    input  logic clk_i,
    input  logic rst_i,
    input  logic [31:0] imem_rdata_i,
    input  logic [31:0] dmem_rdata_i,
    output logic [31:0] imem_addr_o,
    output logic [31:0] dmem_addr_o,
    output logic dmem_re_o,
    output logic [3:0] dmem_wstrb_o,
    output logic [31:0] dmem_wdata_o,

    output logic [31:0] decode_pc_o,
    output logic [31:0] execute_pc_o,
    output logic [31:0] memory_pc_o,
    output logic [31:0] writeback_pc_o,
    output logic [31:0] decode_word_o,
    output logic [31:0] execute_word_o,
    output logic [31:0] memory_word_o,
    output logic [31:0] writeback_word_o,
    output logic [4:0] stage_valid_o,
    output logic stall_o,
    output logic redirect_o,
    output logic [31:0] redirect_pc_o,
    output logic mispredict_o,
    output logic [1:0] forward_a_o,
    output logic [1:0] forward_b_o,
    output logic forward_store_o,
    output logic predict_taken_o,
    output logic retire_valid_o,
    output logic retire_trap_o,
    output logic [31:0] retire_pc_o,
    output logic [31:0] retire_instruction_o,
    output logic [4:0] retire_rd_o,
    output logic [31:0] retire_value_o
);
  pulsar_core u_core (
      .clk_i(clk_i),
      .rst_i(rst_i),
      .imem_addr_o(imem_addr_o),
      .imem_rdata_i(imem_rdata_i),
      .dmem_addr_o(dmem_addr_o),
      .dmem_re_o(dmem_re_o),
      .dmem_wstrb_o(dmem_wstrb_o),
      .dmem_wdata_o(dmem_wdata_o),
      .dmem_rdata_i(dmem_rdata_i),
      .rvfi_valid(retire_valid_o),
      .rvfi_trap(retire_trap_o),
      .rvfi_pc_rdata(retire_pc_o),
      .rvfi_insn(retire_instruction_o),
      .rvfi_rd_addr(retire_rd_o),
      .rvfi_rd_wdata(retire_value_o),
      .rvfi_order(),
      .rvfi_halt(),
      .rvfi_intr(),
      .rvfi_mode(),
      .rvfi_ixl(),
      .rvfi_rs1_addr(),
      .rvfi_rs2_addr(),
      .rvfi_rs1_rdata(),
      .rvfi_rs2_rdata(),
      .rvfi_pc_wdata(),
      .rvfi_mem_addr(),
      .rvfi_mem_rmask(),
      .rvfi_mem_wmask(),
      .rvfi_mem_rdata(),
      .rvfi_mem_wdata()
  );

  assign decode_pc_o = u_core.d_pc_q;
  assign execute_pc_o = u_core.e_pc_q;
  assign memory_pc_o = u_core.m_rvfi_pc_q;
  assign writeback_pc_o = u_core.w_rvfi_pc_q;
  assign decode_word_o = u_core.id_instr;
  assign execute_word_o = u_core.e_instr_q;
  assign memory_word_o = u_core.m_rvfi_insn_q;
  assign writeback_word_o = u_core.w_rvfi_insn_q;
  assign stage_valid_o = {
    u_core.w_valid_q || u_core.w_trap_q,
    u_core.m_valid_q || u_core.m_trap_q,
    u_core.e_valid_q, u_core.d_valid_q, 1'b1
  };
  assign stall_o = u_core.stall && !u_core.redirect;
  assign redirect_o = u_core.redirect;
  assign redirect_pc_o = u_core.redirect_pc;
  assign mispredict_o = u_core.mispredict;
  assign forward_a_o = u_core.e_valid_q && u_core.e_uses_rs1_q ? u_core.fwd_a_sel : 2'b0;
  assign forward_b_o = u_core.e_valid_q && u_core.e_uses_rs2_q ? u_core.fwd_b_sel : 2'b0;
  assign forward_store_o = u_core.m_valid_q && u_core.fwd_store;
  assign predict_taken_o = u_core.btb_pred_taken;
endmodule
