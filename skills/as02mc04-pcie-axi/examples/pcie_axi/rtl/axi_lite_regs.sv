`timescale 1ns/1ps
// One outstanding transaction per direction; AW and W may arrive independently.
module axi_lite_regs (
    input wire clk, input wire resetn, input wire link_up,
    input wire [31:0] s_axi_awaddr, input wire s_axi_awvalid,
    output wire s_axi_awready,
    input wire [31:0] s_axi_wdata, input wire [3:0] s_axi_wstrb,
    input wire s_axi_wvalid, output wire s_axi_wready,
    output reg [1:0] s_axi_bresp, output reg s_axi_bvalid,
    input wire s_axi_bready,
    input wire [31:0] s_axi_araddr, input wire s_axi_arvalid,
    output wire s_axi_arready,
    output wire [31:0] s_axi_rdata, output reg [1:0] s_axi_rresp,
    output reg s_axi_rvalid, input wire s_axi_rready,
    output reg [6:0] leds
);
    reg aw_pending, w_pending;
    reg [31:0] awaddr, wdata;
    reg [3:0] wstrb;
    reg [31:0] scratch, cycles;
    reg [9:0] ram_index;
    // No reset on RAM: write a word before reading it after configuration.
    (* ram_style = "block" *) reg [31:0] ram [0:1023];
    reg [31:0] ram_rdata, csr_rdata;
    reg read_ram;
    integer lane, ram_lane;
    assign s_axi_awready = resetn && !aw_pending && !s_axi_bvalid;
    assign s_axi_wready = resetn && !w_pending && !s_axi_bvalid;
    assign s_axi_arready = resetn && !s_axi_rvalid;
    assign s_axi_rdata = read_ram ? ram_rdata : csr_rdata;
    // Separate synchronous RAM ports, without reset, permit block RAM inference.
    always @(posedge clk) begin
        if (resetn && aw_pending && w_pending && !s_axi_bvalid &&
            awaddr[1:0] == 0 && ((awaddr >= 32'h1000 && awaddr < 32'h2000) || awaddr == 32'h1c))
            for (ram_lane=0; ram_lane<4; ram_lane=ram_lane+1)
                if (wstrb[ram_lane])
                    ram[awaddr == 32'h1c ? ram_index : awaddr[11:2]][ram_lane*8 +: 8] <= wdata[ram_lane*8 +: 8];
        if (s_axi_arvalid && s_axi_arready)
            ram_rdata <= ram[s_axi_araddr == 32'h1c ? ram_index : s_axi_araddr[11:2]];
    end

    always @(posedge clk) begin
        if (!resetn) begin
            aw_pending <= 0; w_pending <= 0;
            awaddr <= 0; wdata <= 0; wstrb <= 0;
            s_axi_bvalid <= 0; s_axi_bresp <= 0;
            s_axi_rvalid <= 0; s_axi_rresp <= 0; csr_rdata <= 0; read_ram <= 0;
            scratch <= 0; leds <= 0; cycles <= 0;
            ram_index <= 0;
        end else begin
            cycles <= cycles + 1;
            if (s_axi_awvalid && s_axi_awready) begin
                awaddr <= s_axi_awaddr; aw_pending <= 1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                wdata <= s_axi_wdata; wstrb <= s_axi_wstrb; w_pending <= 1;
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 0;
            if (aw_pending && w_pending && !s_axi_bvalid) begin
                aw_pending <= 0; w_pending <= 0;
                s_axi_bvalid <= 1; s_axi_bresp <= 0;
                if (awaddr[1:0] != 0) s_axi_bresp <= 2'b10;
                else if (awaddr >= 32'h1000 && awaddr < 32'h2000) begin
                    s_axi_bresp <= 0;
                end else case (awaddr)
                    32'h08: for (lane=0; lane<4; lane=lane+1)
                        if (wstrb[lane]) scratch[lane*8 +: 8] <= wdata[lane*8 +: 8];
                    32'h0c: if (wstrb[0]) leds <= wdata[6:0];
                    32'h18: begin
                        if (wstrb[0]) ram_index[7:0] <= wdata[7:0];
                        if (wstrb[1]) ram_index[9:8] <= wdata[9:8];
                    end
                    32'h1c: s_axi_bresp <= 0;
                    default: s_axi_bresp <= 2'b10;
                endcase
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 0;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1; s_axi_rresp <= 0; csr_rdata <= 0;
                read_ram <= s_axi_araddr[1:0] == 0 &&
                            ((s_axi_araddr >= 32'h1000 && s_axi_araddr < 32'h2000) || s_axi_araddr == 32'h1c);
                if (s_axi_araddr[1:0] != 0) s_axi_rresp <= 2'b10;
                else if (s_axi_araddr >= 32'h1000 && s_axi_araddr < 32'h2000)
                    csr_rdata <= 0;
                else case (s_axi_araddr)
                    32'h00: csr_rdata <= 32'h41303450; // "A04P"
                    32'h04: csr_rdata <= 32'h00010000;
                    32'h08: csr_rdata <= scratch;
                    32'h0c: csr_rdata <= {25'b0, leds};
                    32'h10: csr_rdata <= cycles;
                    32'h14: csr_rdata <= {31'b0, link_up};
                    32'h18: csr_rdata <= {22'b0, ram_index};
                    32'h1c: csr_rdata <= 0;
                    default: s_axi_rresp <= 2'b10;
                endcase
            end
        end
    end
endmodule
