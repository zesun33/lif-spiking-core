// External-port regression, no deposits. Keep timing identical on the historical
// node and the default four-entry design. No stalls are allowed in this suite.
`timescale 1ns/1ps
module packet_regression_tb;
    reg clk=0, rst_n=0, tick=0, we=0, valid=0;
    reg [5:0] addr=0;
    reg [15:0] packet=0;
    reg [71:0] routes=0;
    wire [7:0] spikes;
    wire ready, tx, step_ready;
    wire [15:0] data;
    always #5 clk=~clk;
    lif_mesh_node_2d dut(
        .clk(clk), .rst_n(rst_n), .timestep_tick(tick),
`ifndef HISTORICAL
        .timestep_ready(step_ready),
`endif
        .cfg_we(we), .cfg_addr(addr), .cfg_wdata(8'sd110),
        .v_threshold(16'sd100), .v_rest(16'sd0), .routing_table(routes), .tile_spikes_out(spikes),
        .east_in_valid(valid), .east_in_packet(packet), .east_in_ready(ready),
        .north_in_valid(1'b0), .south_in_valid(1'b0), .west_in_valid(1'b0),
        .north_in_packet(16'd0), .south_in_packet(16'd0), .west_in_packet(16'd0),
        .east_out_valid(tx), .east_out_packet(data), .east_out_ready(1'b1),
        .north_out_ready(1'b1), .west_out_ready(1'b1), .south_out_ready(1'b1));

    integer first, second, spacing, i, emitted, delivered, start_cycle, cycles;
    integer total_pairs=0, total_repeats=0, duplicates=0, drops=0, other=0;
    integer got[0:7];
    always @(posedge clk) if (rst_n) begin
        cycles=cycles+1;
        if (valid && ready !== 1'b1) $fatal(1,"input stalled");
`ifndef HISTORICAL
        if (tick && step_ready !== 1'b1) $fatal(1,"tick stalled");
`endif
        if ($isunknown(spikes) || $isunknown(tx)) $fatal(1,"unknown spike or packet valid");
        if (spikes!=0) begin
            if (emitted==0) start_cycle=cycles;
            if (spikes !== (8'd1 << (emitted==0 ? first : second))) $fatal(1,"unexpected firing");
            if (emitted==1 && cycles-start_cycle!=spacing) $fatal(1,"unexpected spike spacing");
            emitted=emitted+1;
        end
        if (tx) begin
            if (data[15:9]!==7'b1001000 || data[5:0]!==6'd0 || $isunknown(data)) $fatal(1,"invalid packet");
            got[data[8:6]]=got[data[8:6]]+1;
            delivered=delivered+1;
        end
    end
    initial begin
        for (i=0;i<8;i=i+1) routes[i*9 +: 9]={3'd1,3'd0,i[2:0]};
        for (first=0;first<8;first=first+1)
            for (second=0;second<8;second=second+1)
                for (spacing=(first==second ? 6 : 2);spacing<=10;spacing=spacing+1) begin
                    rst_n=0; tick=0; we=0; valid=0;
                    repeat(2) @(negedge clk);
                    emitted=0; delivered=0; cycles=0;
                    for (i=0;i<8;i=i+1) got[i]=0;
                    rst_n=1; we=1; addr=first;
                    @(negedge clk); addr=8+second;
                    @(negedge clk); we=0; valid=1; packet=16'h8008;
                    @(negedge clk); valid=0; tick=1;
                    @(negedge clk); tick=0;
                    if (first==second) begin
                        // Release the two-tick refractory counter before refiring.
                        repeat(2) begin
                            @(negedge clk); tick=1;
                            @(negedge clk); tick=0;
                        end
                        repeat(spacing-6) @(negedge clk);
                    end else repeat(spacing-2) @(negedge clk);
                    valid=1; packet=16'h8048;
                    @(negedge clk); valid=0; tick=1;
                    @(negedge clk); tick=0;
                    repeat(30) @(negedge clk);
                    if (emitted!=2) $fatal(1,"stimulus failed");
                    if (first==second) total_repeats=total_repeats+1;
                    else total_pairs=total_pairs+1;
                    if (delivered!=2 || got[first]!=(first==second ? 2 : 1) || !got[second]) begin
                        if (first!=second && delivered==3 && got[first]==2 && got[second]==1)
                            duplicates=duplicates+1;
                        else if (first==second && delivered==1 && got[first]==1) drops=drops+1;
                        else other=other+1;
                        $display("mismatch first=%0d second=%0d spacing=%0d delivered=%0d",
                                 first,second,spacing,delivered);
                    end
                end
        $display("pairs=%0d repeats=%0d duplicates=%0d drops=%0d other=%0d",
                 total_pairs,total_repeats,duplicates,drops,other);
        if (total_pairs!=504 || total_repeats!=40) $fatal(1,"incomplete sweep");
        if (duplicates+drops+other!=0) $fatal(1,"packet conservation failed");
        $finish;
    end
endmodule
