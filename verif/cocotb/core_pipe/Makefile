include ../common.mk

VERILOG_SOURCES = \
    $(REPO)/rtl/pulsar_alu.sv \
    $(REPO)/rtl/pulsar_regfile.sv \
    $(REPO)/rtl/pulsar_decoder.sv \
    $(REPO)/rtl/pulsar_csr.sv \
    $(REPO)/rtl/pulsar_btb.sv \
    $(REPO)/rtl/pulsar_hazard.sv \
    $(REPO)/rtl/pulsar_core.sv \
    $(REPO)/verif/tb/pulsar_mem_model.sv \
    $(REPO)/verif/tb/tb_pipe_cocotb.sv
COCOTB_TOPLEVEL = tb_pipe_cocotb
COCOTB_TEST_MODULES = test_core_pipe

include $(shell cocotb-config --makefiles)/Makefile.sim
