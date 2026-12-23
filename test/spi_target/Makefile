# defaults
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../../src
PROJECT_SOURCES += spi_target.sv
PROJECT_SOURCES += sync2.sv

# RTL simulation:
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

# Include the testbench sources:
VERILOG_SOURCES += tb_spi_target.sv
TOPLEVEL = tb_spi_target

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test_spi_target

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim