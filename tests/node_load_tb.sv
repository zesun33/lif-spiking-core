// Common workloads for the three architectures, including historical failures.
// Activity counts sampled signal transitions, with invalid payloads masked.
`timescale 1ns/1ps
module node_load_tb;
    parameter DEPTH=4;
    reg clk=0, rst_n=0, step=0, we=0, valid=0, sink_ready=0;
    reg [5:0] addr=0;
    reg [71:0] routes=0;
    wire [7:0] spikes;
    wire ready, tx, step_ready, idle;
    wire [15:0] data;
    always #5 clk=~clk;
`ifdef HISTORICAL
    assign step_ready=1;
    assign idle=!dut.tx_active && !tx;
    lif_mesh_node_2d dut(
`else
    lif_mesh_node_2d #(.MASK_DEPTH(DEPTH)) dut(
        .timestep_ready(step_ready), .idle(idle),
`endif
        .clk(clk), .rst_n(rst_n), .timestep_tick(step),
        .cfg_we(we), .cfg_addr(addr), .cfg_wdata(8'sd110),
        .v_threshold(16'sd100), .v_rest(16'sd0), .routing_table(routes), .tile_spikes_out(spikes),
        .east_in_valid(valid), .east_in_packet(16'h8008), .east_in_ready(ready),
        .north_in_valid(1'b0), .south_in_valid(1'b0), .west_in_valid(1'b0),
        .north_in_packet(16'd0), .south_in_packet(16'd0), .west_in_packet(16'd0),
        .east_out_valid(tx), .east_out_packet(data), .east_out_ready(sink_ready),
        .north_out_ready(1'b1), .west_out_ready(1'b1), .south_out_ready(1'b1));

    integer i, cycle, phase, bursts, emitted, delivered, last_transfer, latency_sum, max_latency;
    integer errors, peak, stalls, toggles, paced, first_injection, wait_step, held;
    integer fired_at[0:127];
    reg [15:0] held_data;
    reg [24:0] prev_bits;
    wire [24:0] io_bits = {spikes,tx,tx ? data : 16'd0};
    reg [24:0] transitions;
    initial begin
        for (i=0;i<8;i=i+1) routes[i*9 +: 9]={3'd1,3'd0,i[2:0]};
        paced=$test$plusargs("paced");
        repeat(2) @(negedge clk);
        rst_n=1; we=1;
        for (i=0;i<8;i=i+1) begin addr=i; @(negedge clk); end
        we=0;
        cycle=0; phase=0; bursts=0; emitted=0; delivered=0; last_transfer=0;
        latency_sum=0; max_latency=0; errors=0; peak=0; stalls=0; toggles=0;
        prev_bits=0; first_injection=-20; wait_step=0; held=0;
        while (cycle<1024) begin
            // The same sixteen row events and 48 tick requests in every run.
            // Allow the node to backpressure the producer between transactions.
            sink_ready=paced || (cycle>=36 && cycle%5!=0);
            valid=(bursts<16 && phase==0 && step_ready &&
                   (!paced || cycle-first_injection>=20));
            step=(bursts<16 && phase!=0);
            @(posedge clk);
            if (valid && ready) begin
                first_injection=cycle;
                phase=1;
            end
            if (step && step_ready) begin
                if (phase==3) begin phase=0; bursts=bursts+1; end
                else phase=phase+1;
            end
            if (step && !step_ready) wait_step=wait_step+1;
            transitions=prev_bits ^ io_bits;
            if ($isunknown(transitions)) $fatal(1,"unknown I/O");
            toggles=toggles+$countones(transitions);
            prev_bits=io_bits;
            if (spikes) begin
                if (spikes!=8'hff || emitted>=128) $fatal(1,"not a full firing mask");
                for (i=0;i<8;i=i+1) fired_at[emitted+i]=cycle;
                emitted=emitted+8;
            end
`ifdef HISTORICAL
            if (dut.tx_active) peak=1;
`else
            if (dut.mask_count>peak) peak=dut.mask_count;
            if (dut.reserved>DEPTH) $fatal(1,"reservation overflow");
            if (held && (!dut.router_local_in_valid || held_data!==dut.router_local_in_packet))
                $fatal(1,"stalled local offer changed");
            held=dut.router_local_in_valid && !dut.router_local_in_ready;
            held_data=dut.router_local_in_packet;
            if (held) stalls=stalls+1;
`endif
            if (tx && sink_ready) begin
                if (delivered>=emitted || data!=={7'b1001000,delivered[2:0],6'd0})
                    errors=errors+1;
                if (delivered<emitted) begin
                    latency_sum=latency_sum+cycle-fired_at[delivered];
                    if (cycle-fired_at[delivered]>max_latency)
                        max_latency=cycle-fired_at[delivered];
                end
                delivered=delivered+1;
                last_transfer=cycle;
            end
            cycle=cycle+1;
            @(negedge clk);
            if (bursts==16 && cycle-last_transfer>16 && idle) begin
                if (emitted!=128) $fatal(1,"stimulus mismatch");
                $display("METRICS emitted=%0d delivered=%0d errors=%0d elapsed=%0d latency_sum=%0d max_latency=%0d peak_masks=%0d toggles=%0d local_stalls=%0d tick_stalls=%0d",emitted,delivered,errors,last_transfer+1,latency_sum,max_latency,peak,toggles,stalls,wait_step);
                if (delivered!=emitted || errors) $fatal(1,"lost or reordered events");
`ifndef HISTORICAL
                if (!paced && (stalls==0 || wait_step==0)) $fatal(1,"no backpressure exercised");
`endif
                $finish;
            end
        end
        $fatal(1,"drain timeout");
    end
endmodule
