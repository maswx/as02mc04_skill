`timescale 1ns/1ps
// Stage 2 example. Loop back one packet at a time and expose a software
// doorbell. A doorbell stays asserted until both XDMA and software ack it.
module user_top (
    `include "ports.svh"
);
    reg [31:0] operand;
    reg [255:0] data;
    reg [31:0] keep;
    reg valid, last;
    assign h2c_ready = resetn && (!valid || c2h_ready);
    assign c2h_data = data;
    assign c2h_keep = keep;
    assign c2h_last = last;
    assign c2h_valid = valid;
    always @(posedge clk) begin
        if (!resetn) valid <= 0;
        else if (h2c_ready) begin
`ifdef STREAM_XOR
            // Hold the mask constant for the packet. Register the result on input.
            data <= h2c_data ^ {8{operand}};
`else
            data <= h2c_data;
`endif
            keep <= h2c_keep;
            last <= h2c_last;
            valid <= h2c_valid;
        end
    end

    reg have_aw, have_w, bv, rv, request, sent, serviced;
    reg [15:0] addr;
    reg [31:0] payload, result, ack_count;
    reg [3:0] strobe;
    assign irq_req = request;
    assign awready = resetn && !have_aw && !bv;
    assign wready = resetn && !have_w && !bv;
    assign arready = resetn && !rv;
    assign bresp = 0;
    assign rresp = 0;
    assign bvalid = bv;
    assign rvalid = rv;
    assign rdata = result;
    integer i;
    always @(posedge clk) begin
        if (!resetn) begin
            have_aw <= 0;
            have_w <= 0;
            bv <= 0;
            rv <= 0;
            request <= 0;
            sent <= 0;
            serviced <= 0;
            ack_count <= 0;
            operand <= 0;
        end else begin
            if (awready && awvalid) begin
                addr <= awaddr[15:0];
                have_aw <= 1;
            end
            if (wready && wvalid) begin
                payload <= wdata;
                strobe <= wstrb;
                have_w <= 1;
            end
            if (request && irq_ack) begin
                ack_count <= ack_count + 1;
                sent <= 1;
            end
            if (request && sent && serviced) request <= 0;
            if (bv && bready) bv <= 0;
            if (have_aw && have_w) begin
                have_aw <= 0;
                have_w <= 0;
                bv <= 1;
                if (addr==8 && strobe[0]) begin
                    if (payload[0] && !request && msi_enable) begin
                        request <= 1;
                        sent <= 0;
                        serviced <= 0;
                    end
                    if (payload[1] && request) serviced <= 1;
                end
                if (addr==16) for (i=0; i<4; i=i+1)
                    if (strobe[i]) operand[i*8+:8] <= payload[i*8+:8];
            end
            if (rv && rready) rv <= 0;
            if (arready && arvalid) begin
                rv <= 1;
                case (araddr[15:0])
                    0: result <= 32'h6d617377; // masw
                    4: result <= {28'd0, sent, request, msi_enable, link_up};
                    12: result <= ack_count;
                    16: result <= operand;
`ifdef STREAM_XOR
                    20: result <= ~operand;
                    24: result <= 32'h584f5231; // XOR1
`elsif MUX
                    20: result <= {17'd0, operand[31] ? operand[30:16] : operand[14:0]};
                    24: result <= 32'h4d555831;
`elsif SUB
                    20: result <= operand - 1;
                    24: result <= 32'h53554231;
`else
                    20: result <= operand + 1;
                    24: result <= 32'h41444431;
`endif
                    default: result <= 0;
                endcase
            end
        end
    end
endmodule
