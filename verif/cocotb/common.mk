# Shared cocotb make settings. Include from a test directory BEFORE the
# cocotb Makefile.sim include.

# cocotb loads a Python VPI library into the simulator; use the distro Icarus
# build (glibc-matched to the system Python), not the oss-cad-suite one.
export PATH := /usr/bin:$(PATH)

REPO := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
COMPILE_ARGS += -I$(REPO)/rtl
export PYTHONPATH := $(REPO)/verif/cocotb/golden:$(PYTHONPATH)
