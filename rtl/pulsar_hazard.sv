// Forwarding and interlock decisions for the 5-stage pipeline.
//
// Forwarding into EX prefers the MEM-stage result (younger) over the
// WB-stage result; loads never forward from MEM because their data only
// arrives in WB. The load-use interlock stalls a consumer in ID for one
// cycle when the producer in EX is a load - except a store consuming the
// load purely as store data (rs2), which instead picks the value up in MEM
// through the WB-to-MEM store-data forward.
module pulsar_hazard (
    // ID-stage consumer (load-use detection)
    input  logic [4:0] id_rs1_i,
    input  logic       id_uses_rs1_i,
    input  logic [4:0] id_rs2_i,
    input  logic       id_uses_rs2_ex_i,

    // EX-stage instruction as producer (for the interlock) ...
    input  logic       ex_is_load_i,
    input  logic [4:0] ex_rd_i,

    // ... and as consumer (forward selection)
    input  logic [4:0] ex_rs1_i,
    input  logic [4:0] ex_rs2_i,

    // MEM-stage producer
    input  logic       mem_writes_rd_i,
    input  logic       mem_is_load_i,
    input  logic [4:0] mem_rd_i,
    // MEM-stage store (store-data forward consumer)
    input  logic       mem_is_store_i,
    input  logic [4:0] mem_rs2_i,

    // WB-stage producer
    input  logic       wb_writes_rd_i,
    input  logic [4:0] wb_rd_i,

    output logic [1:0] fwd_a_sel_o,   // 00 regfile, 01 MEM, 10 WB
    output logic [1:0] fwd_b_sel_o,
    output logic       fwd_store_o,   // WB value replaces store data in MEM
    output logic       stall_o
);
  localparam logic [1:0] FwdNone = 2'b00;
  localparam logic [1:0] FwdMem = 2'b01;
  localparam logic [1:0] FwdWb = 2'b10;

  logic mem_fwd_ok, wb_fwd_ok;
  assign mem_fwd_ok = mem_writes_rd_i && !mem_is_load_i && (mem_rd_i != 5'd0);
  assign wb_fwd_ok = wb_writes_rd_i && (wb_rd_i != 5'd0);

  always_comb begin
    if (mem_fwd_ok && (mem_rd_i == ex_rs1_i)) fwd_a_sel_o = FwdMem;
    else if (wb_fwd_ok && (wb_rd_i == ex_rs1_i)) fwd_a_sel_o = FwdWb;
    else fwd_a_sel_o = FwdNone;
  end

  always_comb begin
    if (mem_fwd_ok && (mem_rd_i == ex_rs2_i)) fwd_b_sel_o = FwdMem;
    else if (wb_fwd_ok && (wb_rd_i == ex_rs2_i)) fwd_b_sel_o = FwdWb;
    else fwd_b_sel_o = FwdNone;
  end

  assign fwd_store_o = mem_is_store_i && wb_fwd_ok && (wb_rd_i == mem_rs2_i);

  assign stall_o = ex_is_load_i && (ex_rd_i != 5'd0) &&
      ((id_uses_rs1_i && (id_rs1_i == ex_rd_i)) ||
       (id_uses_rs2_ex_i && (id_rs2_i == ex_rd_i)));
endmodule
