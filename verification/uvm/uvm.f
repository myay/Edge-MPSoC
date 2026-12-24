// UVM library
+incdir+$UVM_HOME
+incdir+verification/uvm/common
${UVM_HOME}/uvm_pkg.sv

// UVM environment of the SoC
+incdir+verification/uvm/
+incdir+verification/uvm/env
+incdir+verification/uvm/tests
+incdir+verification/uvm/agents/cpu_axi_agent
+incdir+verification/uvm/agents/cpu_axi_agent/sequences
+incdir+verification/uvm/accel/stub
+incdir+verification/uvm/accel/bnn
./verification/uvm/tb_top/cpu_bfm_if.sv
./verification/uvm/common/axi_mon_if.sv
./verification/uvm/tests/test_pkg.sv
./verification/uvm/tb_top/soc_uvm_tb.sv
