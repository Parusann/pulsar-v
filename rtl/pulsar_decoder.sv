// RV32I instruction decoder. Pure combinational: instruction word in, control
// bundle out. Anything outside the RV32I + Zicsr + Zifencei envelope (plus
// ecall/ebreak/mret/wfi) decodes as illegal and traps.
module pulsar_decoder (
    input  logic [31:0] instr_i,

    output logic [4:0]  rd_o,
    output logic [4:0]  rs1_o,
    output logic [4:0]  rs2_o,
    output logic [31:0] imm_o,
    output logic        uses_rs1_o,
    output logic        uses_rs2_o,
    // rs2 is consumed in EX (ALU/branch); stores consume rs2 in MEM instead,
    // which the pipeline's load-use interlock exploits.
    output logic        uses_rs2_ex_o,
    output logic        writes_rd_o,

    output logic [3:0]  alu_op_o,
    output logic [1:0]  alu_a_sel_o,
    output logic        alu_b_imm_o,

    output logic        is_branch_o,
    output logic [2:0]  branch_fn_o,
    output logic        is_jal_o,
    output logic        is_jalr_o,

    output logic        is_load_o,
    output logic        is_store_o,
    output logic [2:0]  mem_fn_o,

    output logic        is_csr_o,
    output logic [1:0]  csr_op_o,
    output logic        csr_use_imm_o,
    output logic        csr_wen_o,

    output logic [1:0]  wb_sel_o,

    output logic        is_ecall_o,
    output logic        is_ebreak_o,
    output logic        is_mret_o,
    output logic        is_fence_i_o,

    output logic        illegal_o
);
  `include "pulsar_defs.svh"

  logic [6:0] opcode;
  logic [2:0] funct3;
  logic [6:0] funct7;

  assign opcode = instr_i[6:0];
  assign rd_o = instr_i[11:7];
  assign funct3 = instr_i[14:12];
  assign rs1_o = instr_i[19:15];
  assign rs2_o = instr_i[24:20];
  assign funct7 = instr_i[31:25];

  logic [31:0] imm_i_type;
  logic [31:0] imm_s_type;
  logic [31:0] imm_b_type;
  logic [31:0] imm_u_type;
  logic [31:0] imm_j_type;
  logic [31:0] imm_z_type;

  assign imm_i_type = {{20{instr_i[31]}}, instr_i[31:20]};
  assign imm_s_type = {{20{instr_i[31]}}, instr_i[31:25], instr_i[11:7]};
  assign imm_b_type = {{19{instr_i[31]}}, instr_i[31], instr_i[7], instr_i[30:25],
                       instr_i[11:8], 1'b0};
  assign imm_u_type = {instr_i[31:12], 12'b0};
  assign imm_j_type = {{11{instr_i[31]}}, instr_i[31], instr_i[19:12], instr_i[20],
                       instr_i[30:21], 1'b0};
  assign imm_z_type = {27'b0, instr_i[19:15]};

  always_comb begin
    imm_o = imm_i_type;
    uses_rs1_o = 1'b0;
    uses_rs2_o = 1'b0;
    uses_rs2_ex_o = 1'b0;
    writes_rd_o = 1'b0;
    alu_op_o = AluAdd;
    alu_a_sel_o = ASelRs1;
    alu_b_imm_o = 1'b1;
    is_branch_o = 1'b0;
    branch_fn_o = funct3;
    is_jal_o = 1'b0;
    is_jalr_o = 1'b0;
    is_load_o = 1'b0;
    is_store_o = 1'b0;
    mem_fn_o = funct3;
    is_csr_o = 1'b0;
    csr_op_o = CsrOpNone;
    csr_use_imm_o = 1'b0;
    csr_wen_o = 1'b0;
    wb_sel_o = WbAlu;
    is_ecall_o = 1'b0;
    is_ebreak_o = 1'b0;
    is_mret_o = 1'b0;
    is_fence_i_o = 1'b0;
    illegal_o = 1'b0;

    case (opcode)
      OpLui: begin
        writes_rd_o = 1'b1;
        alu_a_sel_o = ASelZero;
        imm_o = imm_u_type;
      end

      OpAuipc: begin
        writes_rd_o = 1'b1;
        alu_a_sel_o = ASelPc;
        imm_o = imm_u_type;
      end

      OpJal: begin
        is_jal_o = 1'b1;
        writes_rd_o = 1'b1;
        alu_a_sel_o = ASelPc;
        imm_o = imm_j_type;
        wb_sel_o = WbPc4;
      end

      OpJalr: begin
        if (funct3 != 3'b000) begin
          illegal_o = 1'b1;
        end else begin
          is_jalr_o = 1'b1;
          writes_rd_o = 1'b1;
          uses_rs1_o = 1'b1;
          imm_o = imm_i_type;
          wb_sel_o = WbPc4;
        end
      end

      OpBranch: begin
        if (funct3 == 3'b010 || funct3 == 3'b011) begin
          illegal_o = 1'b1;
        end else begin
          is_branch_o = 1'b1;
          uses_rs1_o = 1'b1;
          uses_rs2_o = 1'b1;
          uses_rs2_ex_o = 1'b1;
          alu_a_sel_o = ASelPc;
          imm_o = imm_b_type;
        end
      end

      OpLoad: begin
        if (funct3 == 3'b011 || funct3 == 3'b110 || funct3 == 3'b111) begin
          illegal_o = 1'b1;
        end else begin
          is_load_o = 1'b1;
          uses_rs1_o = 1'b1;
          writes_rd_o = 1'b1;
          imm_o = imm_i_type;
          wb_sel_o = WbLoad;
        end
      end

      OpStore: begin
        if (funct3 != 3'b000 && funct3 != 3'b001 && funct3 != 3'b010) begin
          illegal_o = 1'b1;
        end else begin
          is_store_o = 1'b1;
          uses_rs1_o = 1'b1;
          uses_rs2_o = 1'b1;
          imm_o = imm_s_type;
        end
      end

      OpOpImm: begin
        uses_rs1_o = 1'b1;
        writes_rd_o = 1'b1;
        imm_o = imm_i_type;
        case (funct3)
          3'b000: alu_op_o = AluAdd;
          3'b010: alu_op_o = AluSlt;
          3'b011: alu_op_o = AluSltu;
          3'b100: alu_op_o = AluXor;
          3'b110: alu_op_o = AluOr;
          3'b111: alu_op_o = AluAnd;
          3'b001: begin
            alu_op_o = AluSll;
            if (funct7 != 7'b0000000) illegal_o = 1'b1;
          end
          default: begin  // 3'b101: SRLI/SRAI
            if (funct7 == 7'b0000000) alu_op_o = AluSrl;
            else if (funct7 == 7'b0100000) alu_op_o = AluSra;
            else illegal_o = 1'b1;
          end
        endcase
      end

      OpOp: begin
        uses_rs1_o = 1'b1;
        uses_rs2_o = 1'b1;
        uses_rs2_ex_o = 1'b1;
        writes_rd_o = 1'b1;
        alu_b_imm_o = 1'b0;
        if (funct7 == 7'b0000000) begin
          case (funct3)
            3'b000: alu_op_o = AluAdd;
            3'b001: alu_op_o = AluSll;
            3'b010: alu_op_o = AluSlt;
            3'b011: alu_op_o = AluSltu;
            3'b100: alu_op_o = AluXor;
            3'b101: alu_op_o = AluSrl;
            3'b110: alu_op_o = AluOr;
            default: alu_op_o = AluAnd;  // 3'b111
          endcase
        end else if (funct7 == 7'b0100000) begin
          if (funct3 == 3'b000) alu_op_o = AluSub;
          else if (funct3 == 3'b101) alu_op_o = AluSra;
          else illegal_o = 1'b1;
        end else begin
          illegal_o = 1'b1;
        end
      end

      OpMiscMem: begin
        // fence: reserved fm/pred/succ fields are architectural no-ops
        if (funct3 == 3'b001) is_fence_i_o = 1'b1;
        else if (funct3 != 3'b000) illegal_o = 1'b1;
      end

      OpSystem: begin
        if (funct3 == 3'b000) begin
          case (instr_i)
            32'h0000_0073: is_ecall_o = 1'b1;
            32'h0010_0073: is_ebreak_o = 1'b1;
            32'h3020_0073: is_mret_o = 1'b1;
            32'h1050_0073: ;  // wfi: no interrupts are implemented, retire as nop
            default: illegal_o = 1'b1;
          endcase
        end else if (funct3 == 3'b100) begin
          illegal_o = 1'b1;
        end else begin
          is_csr_o = 1'b1;
          writes_rd_o = 1'b1;
          csr_op_o = funct3[1:0];
          csr_use_imm_o = funct3[2];
          uses_rs1_o = !funct3[2];
          // csrrs/csrrc with rs1=x0 (or zimm=0) reads without writing
          csr_wen_o = (funct3[1:0] == CsrOpRw) || (instr_i[19:15] != 5'd0);
          imm_o = imm_z_type;
          wb_sel_o = WbCsr;
        end
      end

      default: illegal_o = 1'b1;
    endcase

    // Only 32-bit encodings exist in this implementation (no C extension)
    if (instr_i[1:0] != 2'b11) illegal_o = 1'b1;
  end
endmodule
