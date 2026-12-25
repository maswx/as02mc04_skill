`timescale 1ns/1ps
// One packet in flight. Buffering the entire H2C request allows a blocking
// host write to finish even when no C2H read descriptor has been posted.
module fft_stream (
    input wire clk, resetn,
    input wire [255:0] h2c_data,
    input wire [31:0] h2c_keep,
    input wire h2c_last, h2c_valid,
    output wire h2c_ready,
    output reg [255:0] c2h_data,
    output wire [31:0] c2h_keep,
    output reg c2h_last, c2h_valid,
    input wire c2h_ready,
    output reg error,
    output wire busy
);
    typedef enum logic [2:0] {RECEIVE, DISCARD, CONFIGURE, FEED, DRAIN} state_t;
    state_t state;
    reg [6:0] wr;
    reg [9:0] sample_index;
    wire conf_ready, in_ready, out_valid, out_last, missing, unexpected;
    wire [63:0] out_data;
    wire out_ready = !c2h_valid || c2h_ready;
    assign h2c_ready = resetn && (state == RECEIVE || state == DISCARD);
    assign busy = (state != RECEIVE || wr != 0);

    // Prefetch the next beat on the handshake for lane 7. During a stall
    // both the BRAM address and the lane selection must stay unchanged.
    reg [255:0] frame [0:127];
    reg [255:0] beat;
    wire advance = state == FEED && in_ready && (&sample_index[2:0]);
    wire [6:0] rd = sample_index[9:3] + advance;
    always @(posedge clk) begin
        if (h2c_ready && h2c_valid && state == RECEIVE) frame[wr] <= h2c_data;
        beat <= frame[rd];
    end

    always @(posedge clk) begin
        if (!resetn) begin
            state <= RECEIVE;
            wr <= 0;
            sample_index <= 0;
            error <= 0;
        end else begin
            if (missing || unexpected) error <= 1;
            case (state)
                RECEIVE: if (h2c_valid) begin
                    if (!(&h2c_keep) || h2c_last != (&wr)) begin
                        // Never feed an incomplete packet into a fixed-size FFT.
                        error <= 1;
                        wr <= 0;
                        if (!h2c_last) state <= DISCARD;
                    end else begin
                        wr <= wr + 1'b1;
                        if (h2c_last) state <= CONFIGURE;
                    end
                end
                DISCARD: if (h2c_valid && h2c_last) state <= RECEIVE;
                CONFIGURE: if (conf_ready) state <= FEED;
                FEED: if (in_ready) begin
                    sample_index <= sample_index + 1'b1;
                    if (&sample_index) state <= DRAIN;
                end
                DRAIN: if (c2h_valid && c2h_ready && c2h_last) state <= RECEIVE;
                default: state <= RECEIVE;
            endcase
        end
    end

    fft1024 core (
        .aclk(clk), .aresetn(resetn),
        .s_axis_config_tdata(8'h01), // forward, fixed N and no scaling
        .s_axis_config_tvalid(state == CONFIGURE), .s_axis_config_tready(conf_ready),
        .s_axis_data_tdata(beat[32*sample_index[2:0] +: 32]),
        .s_axis_data_tvalid(state == FEED), .s_axis_data_tready(in_ready),
        .s_axis_data_tlast(&sample_index),
        .m_axis_data_tdata(out_data), .m_axis_data_tvalid(out_valid),
        .m_axis_data_tready(out_ready), .m_axis_data_tlast(out_last),
        .event_tlast_missing(missing), .event_tlast_unexpected(unexpected),
        .event_frame_started(), .event_status_channel_halt(),
        .event_data_in_channel_halt(), .event_data_out_channel_halt()
    );

    // Each component grows to 16 + log2(1024) + 1 signed bits. Ignore
    // byte padding and explicitly extend to the host's signed int32 ABI.
    wire [31:0] re = {{5{out_data[26]}}, out_data[26:0]};
    wire [31:0] im = {{5{out_data[58]}}, out_data[58:32]};
    reg [1:0] lane;
    assign c2h_keep = 32'hffff_ffff;
    always @(posedge clk) begin
        if (!resetn) begin
            lane <= 0;
            c2h_valid <= 0;
            c2h_last <= 0;
        end else if (out_ready) begin
            c2h_valid <= out_valid && (&lane);
            c2h_last <= out_valid && out_last;
            if (out_valid) begin
                c2h_data <= {im, re, c2h_data[255:64]};
                lane <= lane + 1'b1;
            end
        end
    end
endmodule
