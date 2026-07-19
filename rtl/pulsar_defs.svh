// Shared constants for the Pulsar-V core, included inside each module body.
// Deliberately localparams in an include file rather than a SystemVerilog
// package: every tool in the flow (Icarus 12, Yosys read_verilog, Verilator,
// Verible) accepts this subset, while package imports do not survive the
// Yosys frontend used for synthesis and formal.
// NOTE: no include guard on purpose - the file is included once per module
// scope, and a guard would empty every inclusion after the first.

// Major opcodes (instr[6:0])
localparam logic [6:0] OpLui = 7'h37;
localparam logic [6:0] OpAuipc = 7'h17;
localparam logic [6:0] OpJal = 7'h6f;
localparam logic [6:0] OpJalr = 7'h67;
localparam logic [6:0] OpBranch = 7'h63;
localparam logic [6:0] OpLoad = 7'h03;
localparam logic [6:0] OpStore = 7'h23;
localparam logic [6:0] OpOpImm = 7'h13;
localparam logic [6:0] OpOp = 7'h33;
localparam logic [6:0] OpMiscMem = 7'h0f;
localparam logic [6:0] OpSystem = 7'h73;

// ALU operations
localparam logic [3:0] AluAdd = 4'd0;
localparam logic [3:0] AluSub = 4'd1;
localparam logic [3:0] AluSll = 4'd2;
localparam logic [3:0] AluSlt = 4'd3;
localparam logic [3:0] AluSltu = 4'd4;
localparam logic [3:0] AluXor = 4'd5;
localparam logic [3:0] AluSrl = 4'd6;
localparam logic [3:0] AluSra = 4'd7;
localparam logic [3:0] AluOr = 4'd8;
localparam logic [3:0] AluAnd = 4'd9;

// ALU operand A select
localparam logic [1:0] ASelRs1 = 2'd0;
localparam logic [1:0] ASelPc = 2'd1;
localparam logic [1:0] ASelZero = 2'd2;

// Writeback select
localparam logic [1:0] WbAlu = 2'd0;
localparam logic [1:0] WbLoad = 2'd1;
localparam logic [1:0] WbPc4 = 2'd2;
localparam logic [1:0] WbCsr = 2'd3;

// CSR operation (matches funct3[1:0] of SYSTEM CSR instructions)
localparam logic [1:0] CsrOpNone = 2'd0;
localparam logic [1:0] CsrOpRw = 2'd1;
localparam logic [1:0] CsrOpRs = 2'd2;
localparam logic [1:0] CsrOpRc = 2'd3;

// Branch funct3
localparam logic [2:0] BrEq = 3'b000;
localparam logic [2:0] BrNe = 3'b001;
localparam logic [2:0] BrLt = 3'b100;
localparam logic [2:0] BrGe = 3'b101;
localparam logic [2:0] BrLtu = 3'b110;
localparam logic [2:0] BrGeu = 3'b111;

// Exception causes (mcause values, interrupt bit clear)
localparam logic [4:0] CauseMisalignedFetch = 5'd0;
localparam logic [4:0] CauseIllegal = 5'd2;
localparam logic [4:0] CauseBreakpoint = 5'd3;
localparam logic [4:0] CauseMisalignedLoad = 5'd4;
localparam logic [4:0] CauseMisalignedStore = 5'd6;
localparam logic [4:0] CauseEcallM = 5'd11;

// CSR addresses
localparam logic [11:0] CsrMstatus = 12'h300;
localparam logic [11:0] CsrMisa = 12'h301;
localparam logic [11:0] CsrMie = 12'h304;
localparam logic [11:0] CsrMtvec = 12'h305;
localparam logic [11:0] CsrMstatush = 12'h310;
localparam logic [11:0] CsrMscratch = 12'h340;
localparam logic [11:0] CsrMepc = 12'h341;
localparam logic [11:0] CsrMcause = 12'h342;
localparam logic [11:0] CsrMtval = 12'h343;
localparam logic [11:0] CsrMip = 12'h344;
localparam logic [11:0] CsrMcycle = 12'hb00;
localparam logic [11:0] CsrMinstret = 12'hb02;
localparam logic [11:0] CsrMcycleh = 12'hb80;
localparam logic [11:0] CsrMinstreth = 12'hb82;
localparam logic [11:0] CsrCycle = 12'hc00;
localparam logic [11:0] CsrInstret = 12'hc02;
localparam logic [11:0] CsrCycleh = 12'hc80;
localparam logic [11:0] CsrInstreth = 12'hc82;
localparam logic [11:0] CsrMvendorid = 12'hf11;
localparam logic [11:0] CsrMarchid = 12'hf12;
localparam logic [11:0] CsrMimpid = 12'hf13;
localparam logic [11:0] CsrMhartid = 12'hf14;

// Custom machine-mode performance counters (0x7c0..0x7c7 custom space)
localparam logic [11:0] CsrLdStall = 12'h7c0;   // load-use interlock stall cycles
localparam logic [11:0] CsrFlush = 12'h7c1;     // control-flow mispredict flushes
localparam logic [11:0] CsrCfRet = 12'h7c2;     // control-flow instructions retired
localparam logic [11:0] CsrCfTaken = 12'h7c3;   // control-flow retired that redirected
localparam logic [11:0] CsrBrRet = 12'h7c4;     // conditional branches retired
localparam logic [11:0] CsrBrTaken = 12'h7c5;   // conditional branches taken
localparam logic [11:0] CsrBtbHit = 12'h7c6;    // control-flow with a BTB hit at fetch
localparam logic [11:0] CsrBtbRight = 12'h7c7;  // control-flow predicted fully correctly

// misa: MXL=32, I extension only
localparam logic [31:0] MisaValue = 32'h4000_0100;
