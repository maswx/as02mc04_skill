`timescale 1ns/1ps
module tb;
    reg clk=0, resetn=0, link_up=1, msi_enable=0, irq_ack=0;
    reg [255:0] h2c_data;
    reg [31:0] h2c_keep;
    reg h2c_last, h2c_valid=0, c2h_ready=0;
    reg [31:0] awaddr=0, wdata=0, araddr=0;
    reg [2:0] awprot=0, arprot=0;
    reg [3:0] wstrb=15;
    reg awvalid=0, wvalid=0, bready=0, arvalid=0, rready=0;
    wire irq_req, h2c_ready, c2h_last, c2h_valid;
    wire [255:0] c2h_data;
    wire [31:0] c2h_keep, rdata;
    reg [255:0] expected;
    wire [1:0] bresp, rresp;
    wire awready, wready, bvalid, arready, rvalid;
    always #2 clk=~clk;
    user_top dut(.*);
    task automatic wr(input int a, v, input bit reverse);
        @(negedge clk);
        awaddr=a; wdata=v; awvalid=!reverse; wvalid=reverse;
        @(posedge clk); if (!awready || !wready) $fatal;
        @(negedge clk); awvalid=reverse; wvalid=!reverse;
        @(posedge clk); if (reverse ? !awready : !wready) $fatal;
        @(negedge clk); awvalid=0; wvalid=0;
        repeat(3) @(negedge clk);
        if (!bvalid || bresp!=0) $fatal;
        bready=1; @(negedge clk); bready=0;
    endtask
    task automatic rd(input int a, v);
        @(negedge clk); araddr=a; arvalid=1;
        @(posedge clk); if (!arready) $fatal;
        @(negedge clk); arvalid=0;
        repeat(4) begin
            if (!rvalid || rresp!=0 || rdata!==v) $fatal(1,"addr=%h data=%h expected=%h",a,rdata,v);
            @(negedge clk);
        end
        rready=1; @(negedge clk); rready=0;
    endtask
    initial begin
        $dumpfile("test.vcd"); $dumpvars(0,tb);
        repeat(5) @(negedge clk);
        resetn=1;
        rd(0,32'h6d617377); wr(8,1,0); rd(4,1);
        msi_enable=1; wr(8,1,1); rd(4,7);
        @(negedge clk); irq_ack=1; @(negedge clk); irq_ack=0;
        rd(4,15); rd(12,1); wr(8,2,0); rd(4,11);
        wr(8,1,0); wr(8,2,1); rd(4,7);
        @(negedge clk); irq_ack=1; @(negedge clk); irq_ack=0;
        rd(12,2); rd(4,11);
        wr(16,32'h01020304,1); wstrb=5; wr(16,32'h11223344,0); rd(16,32'h01220344);
`ifdef STREAM_XOR
        rd(20,32'hfedd_fcbb); rd(24,32'h584f5231);
`elsif MUX
        rd(20,32'h0344); rd(24,32'h4d555831);
        wstrb=15; wr(16,32'h9234abcd,0); rd(20,32'h1234);
`elsif SUB
        rd(20,32'h01220343); rd(24,32'h53554231);
`else
        rd(20,32'h01220345); rd(24,32'h41444431);
`endif
        for (int i=0;i<64;i++) begin
            h2c_keep=i==63 ? 32'hffff : '1;
            for (int lane=0;lane<8;lane++) begin
                h2c_data[lane*32 +: 32] = (8*i+lane);
`ifdef STREAM_XOR
                expected[lane*32 +: 32] = (8*i+lane) ^ 32'h01220344;
`else
                expected[lane*32 +: 32] = (8*i+lane);
`endif
            end
            h2c_last=i==63; h2c_valid=1;
            @(posedge clk); if (!h2c_ready) $fatal;
            @(negedge clk); h2c_valid=0;
            repeat (3) begin
                if (!c2h_valid || h2c_ready || c2h_data!==expected || c2h_keep!==h2c_keep || c2h_last!==h2c_last) $fatal;
                @(negedge clk);
            end
            c2h_ready=1; @(negedge clk); c2h_ready=0;
            if (c2h_valid) $fatal;
        end
        $display("PASS AXI-Lite, stream backpressure, MSI disabled and both ack orders");
        $finish;
    end
    initial #50000 $fatal;
endmodule
