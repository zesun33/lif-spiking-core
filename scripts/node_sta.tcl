# Nangate45 typical, pre-placement. One clock, ideal source, no interconnect.
read_liberty NangateOpenCellLibrary_typical.lib
read_verilog mapped.v
link_design lif_mesh_node_2d
create_clock -name clk -period 10.0 [get_ports clk]
set_input_delay -clock clk 1.0 [get_ports {rst_n timestep_tick cfg_we cfg_addr* cfg_wdata* v_threshold* v_rest* routing_table* *_in_valid *_in_packet *_out_ready}]
set_output_delay -clock clk 1.0 [all_outputs]
set_load 5.0 [all_outputs]
check_setup -verbose
report_checks -path_delay max -fields {slew cap} -digits 4
report_checks -path_delay min -fields {slew cap} -digits 4
report_worst_slack -max -digits 4
report_worst_slack -min -digits 4
report_tns -digits 4
exit
