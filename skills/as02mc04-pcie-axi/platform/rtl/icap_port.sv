`timescale 1ns/1ps
// One word in flight. The 250 MHz side holds payload until the 62.5 MHz
// side has asserted CSIB for exactly one rising edge. Both clocks are timed.
module icap_port(
    input wire clk, resetn, we,
    input wire [31:0] data,
    output wire ready, avail, done, fault
);
    wire cfg_clk, raw_avail, raw_done, raw_error;
    BUFGCE_DIV #(.BUFGCE_DIVIDE(4), .SIM_DEVICE("ULTRASCALE_PLUS")) cfg_div
        (.I(clk), .CE(1'b1), .CLR(1'b0), .O(cfg_clk));

    (* ASYNC_REG="TRUE" *) reg [2:0] avail_sync=0, done_sync=0, err_sync=0;
    reg prev_done=0;
    always @(posedge clk) begin
        avail_sync <= {avail_sync[1:0],raw_avail};
        done_sync <= {done_sync[1:0],raw_done};
        err_sync <= {err_sync[1:0],raw_error};
        prev_done <= done_sync[2];
    end
    assign avail = avail_sync[2];
    // PRDONE may already be high before loading. Only accept a fresh edge.
    assign done = done_sync[2] && !prev_done;
    assign fault = err_sync[2];

    reg [31:0] payload=0;
    reg req=0, ack=0;
    reg [1:0] request_pipe=0, ack_pipe=0;
    assign ready = (req == ack_pipe[1]);
    always @(posedge clk) begin
        ack_pipe <= {ack_pipe[0],ack};
        if (we && ready && resetn) begin
            req <= !req;
            payload <= data;
        end
    end
    wire [31:0] reversed;
    for (genvar n=0; n<32; n=n+1) begin: bits
        assign reversed[n] = payload[n^7];
    end
    reg [31:0] cfg_word=0;
    reg issue=0;
    always @(posedge cfg_clk) begin
        request_pipe <= {request_pipe[0],req};
        issue <= !issue && (request_pipe[1] != ack);
        cfg_word <= reversed;
        if (issue) ack <= request_pipe[1];
    end
    ICAPE3 config_port (
        .CLK(cfg_clk), .CSIB(!issue), .RDWRB(1'b0), .I(cfg_word), .O(),
        .AVAIL(raw_avail), .PRDONE(raw_done), .PRERROR(raw_error)
    );
endmodule
