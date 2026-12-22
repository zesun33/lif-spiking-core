// =============================================================================
// Module: lif_mesh_node_2d
// Description: Integrated 2D Mesh Neuromorphic Node combining an 8x8 LIF Core
//              Tile with a 5-Port AER Router and bidirectional spike translation.
// =============================================================================

`timescale 1ns / 1ps

module lif_mesh_node_2d #(
    parameter TILE_X       = 0,
    parameter TILE_Y       = 0,
    parameter COORD_WIDTH  = 3,
    parameter AXON_WIDTH   = 3,
    parameter PACKET_WIDTH = 16,
    parameter WEIGHT_WIDTH = 8,
    parameter MEM_WIDTH    = 16,
    parameter integer MASK_DEPTH = 4
)(
    input  wire                             clk,
    input  wire                             rst_n,

    // Hold timestep_tick until a rising edge with timestep_ready.
    input  wire                             timestep_tick,

    // Synaptic register configuration port
    input  wire                             cfg_we,
    input  wire [5:0]                       cfg_addr,
    input  wire signed [WEIGHT_WIDTH-1:0]   cfg_wdata,
    output wire signed [WEIGHT_WIDTH-1:0]   cfg_rdata,

    // Hyperparameters
    input  wire signed [MEM_WIDTH-1:0]      v_threshold,
    input  wire signed [MEM_WIDTH-1:0]      v_rest,

    // Static Routing Table: Where does neuron i send its spikes?
    // [i]: {dst_x[2:0], dst_y[2:0], dst_axon[2:0]}
    input  wire [8*(2*COORD_WIDTH+AXON_WIDTH)-1:0] routing_table,

    // Direct Tile Status Egress
    output wire [7:0]                       tile_spikes_out,
    output wire [7:0]                       tile_refractory_bus,

    // --- External Network Mesh Links (N, S, E, W) ---
    // Port 1: North Link
    input  wire                             north_in_valid,
    input  wire [PACKET_WIDTH-1:0]          north_in_packet,
    output wire                             north_in_ready,
    output wire                             north_out_valid,
    output wire [PACKET_WIDTH-1:0]          north_out_packet,
    input  wire                             north_out_ready,

    // Port 2: South Link
    input  wire                             south_in_valid,
    input  wire [PACKET_WIDTH-1:0]          south_in_packet,
    output wire                             south_in_ready,
    output wire                             south_out_valid,
    output wire [PACKET_WIDTH-1:0]          south_out_packet,
    input  wire                             south_out_ready,

    // Port 3: East Link
    input  wire                             east_in_valid,
    input  wire [PACKET_WIDTH-1:0]          east_in_packet,
    output wire                             east_in_ready,
    output wire                             east_out_valid,
    output wire [PACKET_WIDTH-1:0]          east_out_packet,
    input  wire                             east_out_ready,

    // Port 4: West Link
    input  wire                             west_in_valid,
    input  wire [PACKET_WIDTH-1:0]          west_in_packet,
    output wire                             west_in_ready,
    output wire                             west_out_valid,
    output wire [PACKET_WIDTH-1:0]          west_out_packet,
    input  wire                             west_out_ready,
    output wire                             timestep_ready,
    output wire                             idle
);

    // =========================================================================
    // 1. Internal Interconnect Signals
    // =========================================================================
    wire                    router_idle;
    wire                    router_local_in_valid;
    wire [PACKET_WIDTH-1:0] router_local_in_packet;
    wire                    router_local_in_ready;

    wire                    router_local_out_valid;
    wire [PACKET_WIDTH-1:0] router_local_out_packet;
    reg                     router_local_out_ready;

    reg                     tile_spike_in_valid;
    reg  [7:0]              tile_axon_spikes_in;
    wire [7:0]              raw_neuron_spikes;

    assign tile_spikes_out = raw_neuron_spikes;

    // =========================================================================
    // 2. Instantiate 5-Port 2D Mesh AER Router
    // =========================================================================
    lif_router_2d #(
        .TILE_X       (TILE_X),
        .TILE_Y       (TILE_Y),
        .COORD_WIDTH  (COORD_WIDTH),
        .AXON_WIDTH   (AXON_WIDTH),
        .PACKET_WIDTH (PACKET_WIDTH),
        .FIFO_DEPTH   (4)
    ) u_router (
        .clk              (clk),
        .rst_n            (rst_n),

        .idle             (router_idle),
        .local_in_valid   (router_local_in_valid),
        .local_in_packet  (router_local_in_packet),
        .local_in_ready   (router_local_in_ready),

        .local_out_valid  (router_local_out_valid),
        .local_out_packet (router_local_out_packet),
        .local_out_ready  (router_local_out_ready),

        .north_in_valid   (north_in_valid),
        .north_in_packet  (north_in_packet),
        .north_in_ready   (north_in_ready),
        .north_out_valid  (north_out_valid),
        .north_out_packet (north_out_packet),
        .north_out_ready  (north_out_ready),

        .south_in_valid   (south_in_valid),
        .south_in_packet  (south_in_packet),
        .south_in_ready   (south_in_ready),
        .south_out_valid  (south_out_valid),
        .south_out_packet (south_out_packet),
        .south_out_ready  (south_out_ready),

        .east_in_valid    (east_in_valid),
        .east_in_packet   (east_in_packet),
        .east_in_ready    (east_in_ready),
        .east_out_valid   (east_out_valid),
        .east_out_packet  (east_out_packet),
        .east_out_ready   (east_out_ready),

        .west_in_valid    (west_in_valid),
        .west_in_packet   (west_in_packet),
        .west_in_ready    (west_in_ready),
        .west_out_valid   (west_out_valid),
        .west_out_packet  (west_out_packet),
        .west_out_ready   (west_out_ready)
    );

    // =========================================================================
    // 3. Egress AER Packetizer (Neuron Spikes -> Router Local In)
    // Serializes up to 8 parallel neuron spikes into AER packets
    // =========================================================================
    // A credit is reserved when the tile accepts a timestep. The tile
    // registers inputs, then registers the firing mask one clock later.
    // Count both pipeline stages until the mask reaches this FIFO. A tick
    // with no firing consumes no storage after that point.
    localparam INDEX_W = (MASK_DEPTH > 1) ? $clog2(MASK_DEPTH) : 1;
    localparam COUNT_W = $clog2(MASK_DEPTH+1);
    reg [7:0] mask_fifo [0:MASK_DEPTH-1];
    reg [INDEX_W-1:0] rd_idx, wr_idx;
    reg [COUNT_W-1:0] mask_count;
    reg [1:0] tick_pipe;
    reg input_in_pipe;
    wire [COUNT_W+1:0] reserved = {2'b0,mask_count} + tick_pipe[0] + tick_pipe[1];
    assign timestep_ready = rst_n && reserved < MASK_DEPTH;
    wire take_tick = timestep_tick && timestep_ready;
    assign idle = router_idle && !input_in_pipe && reserved == 0;

    wire push_mask = tick_pipe[1] && (|raw_neuron_spikes);
    wire [7:0] head = mask_fifo[rd_idx];
    // Serve the lowest remaining bit. A pending offer never changes until
    // accepted. Routing tables are configuration, held fixed while active.
    wire [2:0] serialize_idx = head[0] ? 3'd0 : head[1] ? 3'd1 :
                               head[2] ? 3'd2 : head[3] ? 3'd3 :
                               head[4] ? 3'd4 : head[5] ? 3'd5 :
                               head[6] ? 3'd6 : 3'd7;
    wire [7:0] remaining = head & (head - 8'd1);
    wire accept_packet = router_local_in_valid && router_local_in_ready;
    wire pop_mask = accept_packet && (remaining == 0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_idx <= 0;
            wr_idx <= 0;
            mask_count <= 0;
            tick_pipe <= 0;
            input_in_pipe <= 0;
        end else begin
            tick_pipe <= {tick_pipe[0], take_tick};
            input_in_pipe <= tile_spike_in_valid;
            if (push_mask) begin
                mask_fifo[wr_idx] <= raw_neuron_spikes;
                wr_idx <= (wr_idx == MASK_DEPTH-1) ? 0 : wr_idx + 1'b1;
            end
            if (pop_mask)
                rd_idx <= (rd_idx == MASK_DEPTH-1) ? 0 : rd_idx + 1'b1;
            else if (accept_packet)
                mask_fifo[rd_idx] <= remaining;

            case ({push_mask, pop_mask})
                2'b10: mask_count <= mask_count + 1'b1;
                2'b01: mask_count <= mask_count - 1'b1;
                default: mask_count <= mask_count;
            endcase
        end
    end

    // Extract routing destination from table for the active neuron
    wire [8:0] route_entry = routing_table[serialize_idx*9 +: 9];
    wire [2:0] target_dst_x = route_entry[8:6];
    wire [2:0] target_dst_y = route_entry[5:3];
    wire [2:0] target_axon  = route_entry[2:0];

    assign router_local_in_valid = mask_count != 0;
    assign router_local_in_packet = {
        1'b1,
        target_dst_x,
        target_dst_y,
        target_axon,
        TILE_X[2:0],
        TILE_Y[2:0]
    };

    // =========================================================================
    // 4. Ingress AER Depacketizer (Router Local Out -> Tile Axon Inputs)
    // =========================================================================
    always @(*) begin
        router_local_out_ready = 1'b1;
        if (router_local_out_valid) begin
            tile_spike_in_valid = 1'b1;
            tile_axon_spikes_in = (8'd1 << router_local_out_packet[8:6]); // Decoded axon
        end else begin
            tile_spike_in_valid = 1'b0;
            tile_axon_spikes_in = 8'd0;
        end
    end

    // =========================================================================
    // 5. Instantiate 8x8 LIF Core Tile
    // =========================================================================
    lif_tile_8x8 #(
        .WEIGHT_WIDTH (WEIGHT_WIDTH),
        .MEM_WIDTH    (MEM_WIDTH)
    ) u_tile (
        .clk               (clk),
        .rst_n             (rst_n),
        .timestep_tick     (take_tick),
        .spike_in_valid    (tile_spike_in_valid),
        .axon_spikes_in    (tile_axon_spikes_in),
        .cfg_we            (cfg_we),
        .cfg_addr          (cfg_addr),
        .cfg_wdata         (cfg_wdata),
        .cfg_rdata         (cfg_rdata),
        .v_threshold       (v_threshold),
        .v_rest            (v_rest),
        .neuron_spikes_out (raw_neuron_spikes),
        .in_refractory_bus (tile_refractory_bus)
    );

endmodule
