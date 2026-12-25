`timescale 1ns/1ps
module tb_axi_lite_regs;
    reg clk=0;
    always #2 clk=~clk;
    reg resetn=0, link_up=1;
    reg [31:0] awaddr=0, wdata=0, araddr=0;
    reg [3:0] wstrb=0;
    reg awvalid=0, wvalid=0, bready=0, arvalid=0, rready=0;
    wire awready,wready,bvalid,arready,rvalid;
    wire [31:0] rdata;
    wire [1:0] bresp,rresp;
    wire [6:0] leds;
    axi_lite_regs dut (.clk(clk), .resetn(resetn), .link_up(link_up), .leds(leds),
        .s_axi_awaddr(awaddr),.s_axi_awvalid(awvalid),.s_axi_awready(awready),
        .s_axi_wdata(wdata),.s_axi_wstrb(wstrb),.s_axi_wvalid(wvalid),.s_axi_wready(wready),
        .s_axi_bresp(bresp),.s_axi_bvalid(bvalid),.s_axi_bready(bready),
        .s_axi_araddr(araddr),.s_axi_arvalid(arvalid),.s_axi_arready(arready),
        .s_axi_rdata(rdata),.s_axi_rresp(rresp),.s_axi_rvalid(rvalid),.s_axi_rready(rready));
    initial begin #1000000; $fatal(1,"Watchdog timeout"); end
    task automatic send_aw(input [31:0] addr,input integer delay_cycles);
        repeat(delay_cycles) @(negedge clk);
        @(negedge clk); awaddr=addr; awvalid=1;
        do @(posedge clk); while(!awready);
        @(negedge clk); awvalid=0;
    endtask
    task automatic send_w(input [31:0] value,input [3:0] mask,input integer delay_cycles);
        repeat(delay_cycles) @(negedge clk);
        @(negedge clk); wdata=value; wstrb=mask; wvalid=1;
        do @(posedge clk); while(!wready);
        @(negedge clk); wvalid=0;
    endtask
    task automatic wr(input [31:0] addr,input [31:0] value,input [3:0] mask,
                      input integer adelay,input integer wdelay,input [1:0] resp);
        fork send_aw(addr,adelay); send_w(value,mask,wdelay); join
        wait(bvalid); @(negedge clk);
        repeat(4) begin
            if(!bvalid || bresp!==resp) $fatal(1,"Write response/backpressure addr=%h resp=%h",addr,bresp);
            @(negedge clk);
        end
        bready=1; @(negedge clk); bready=0;
    endtask
    task automatic rd(input [31:0] addr,input [31:0] expected,input [1:0] resp);
        @(negedge clk); araddr=addr; arvalid=1;
        do @(posedge clk); while(!arready);
        @(negedge clk); arvalid=0;
        wait(rvalid); @(negedge clk);
        repeat(4) begin
            if(!rvalid || rdata!==expected || rresp!==resp)
                $fatal(1,"Read/backpressure addr=%h expected=%h got=%h resp=%h",addr,expected,rdata,rresp);
            @(negedge clk);
        end
        rready=1; @(negedge clk); rready=0;
    endtask
    integer i;
    initial begin
        repeat(5) @(negedge clk); resetn=1;
        rd(0,32'h41303450,0); rd(4,32'h10000,0); rd(8,0,0); rd('h14,1,0);
        wr(8,32'h12345678,15,0,5,0); rd(8,32'h12345678,0);
        wr(8,32'hdeadbeef,5,5,0,0); rd(8,32'h12ad56ef,0);
        wr(8,32'hffffffff,0,0,0,0); rd(8,32'h12ad56ef,0);
        wr(12,32'h55,1,0,0,0); rd(12,32'h55,0);
        if(leds!==7'h55) $fatal(1,"LED decode");
        for(i=0;i<1024;i=i+1) wr('h1000+4*i,32'h9e370000^i,15,i%3,(i+1)%3,0);
        for(i=0;i<1024;i=i+1) rd('h1000+4*i,32'h9e370000^i,0);
        wr('h1000,32'h11223344,10,0,0,0); rd('h1000,32'h11373300,0);
        // The indirect window reaches the same BRAM, including the last word.
        for(i=0;i<1024;i=i+1) begin
            wr('h18,i,15,0,0,0); rd('h1c,i==0?32'h11373300:(32'h9e370000^i),0);
            wr('h1c,32'hace00000^i,15,1,0,0);
        end
        for(i=0;i<1024;i=i+1) rd('h1000+4*i,32'hace00000^i,0);
        wr('h18,'h3ff,15,0,0,0); wr('h18,'h11,1,0,0,0); rd('h18,'h311,0);
        wr('h18,0,2,0,0,0); rd('h18,'h11,0);
        // Read and write channels operate independently.
        fork wr(8,32'hcafebabe,15,0,4,0); rd(0,32'h41303450,0); join
        rd(8,32'hcafebabe,0);
        wr(0,0,15,0,0,2); rd(0,32'h41303450,0);
        wr('h2000,0,15,0,0,2); rd('h2000,0,2);
        wr('h10008,0,15,0,0,2); rd('h10008,0,2);
        wr(9,0,15,0,0,2); rd(9,0,2);
        // Reset with a buffered AW and a stalled read response.
        send_aw(8,0);
        @(negedge clk); araddr=0; arvalid=1;
        @(negedge clk); arvalid=0; resetn=0;
        repeat(3) @(negedge clk);
        if(bvalid || rvalid || awready || wready || arready) $fatal(1,"Reset protocol");
        resetn=1; rd(8,0,0); wr(8,32'habcdef01,15,2,0,0); rd(8,32'habcdef01,0);
        $display("PASS: AXI-Lite independent AW/W, WSTRB, backpressure, 1024 direct/indirect RAM words, concurrency, decode and reset");
        $finish;
    end
endmodule
