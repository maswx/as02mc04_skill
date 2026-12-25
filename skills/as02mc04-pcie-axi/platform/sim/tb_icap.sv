`timescale 1ns/1ps
// Static port timing test. These stubs check ICAP pins, not the FPGA parser.
module BUFGCE_DIV #(parameter BUFGCE_DIVIDE=4, parameter SIM_DEVICE="ULTRASCALE_PLUS")
    (input wire I, CE, CLR, output wire O);
    reg [1:0] phase=0;
    always @(posedge I) if(CLR) phase<=0; else if(CE) phase<=phase+1;
    assign O=phase[1];
endmodule
module ICAPE3(input wire CLK, CSIB, RDWRB, input wire [31:0] I,
              output wire [31:0] O, output wire AVAIL, PRDONE, PRERROR);
    reg complete=1, fault=0;
    integer n=0;
    assign AVAIL=1;
    assign PRDONE=complete;
    assign PRERROR=fault;
    assign O=0;
    always @(posedge CLK) if(!CSIB) begin
        if(RDWRB) $fatal(1,"ICAP expected write");
        case(n)
            0: if(I!==32'h5599aa66) $fatal(1,"sync bit order");
            1: if(I!==32'h80c4a2e6) $fatal(1,"payload bit order");
            2: if(I!==32'h04000000) $fatal(1,"NOP bit order");
            default: $fatal(1,"extra ICAP word");
        endcase
        n=n+1;
    end
endmodule
module tb_icap;
    reg clk=0, resetn=0, we=0;
    reg [31:0] data=0;
    wire ready, avail, done, fault;
    always #2 clk=~clk;
    icap_port dut(.*);
    task send(input [31:0] word);
        @(negedge clk);
        while (!ready) @(negedge clk);
        data=word; we=1;
        @(negedge clk); we=0; data='x;
        if(ready) $fatal(1,"ack too early");
    endtask
    initial begin #5000; $fatal(1,"timeout"); end
    initial begin
        repeat(10) @(negedge clk);
        resetn=1;
        if(!avail || done) $fatal(1,"unexpected initial status");
        send(32'haa995566);
        dut.config_port.complete=0;
        send(32'h01234567);
        send(32'h20000000);
        wait(ready);
        if(dut.config_port.n!=3) $fatal(1,"word count");
        dut.config_port.complete=1;
        wait(done);
        repeat(3) @(negedge clk);
        if(done) $fatal(1,"stale done");
        dut.config_port.fault=1;
        wait(fault);
        $display("PASS ICAP handshakes, CSIB pulses, bit order and status");
        $finish;
    end
endmodule
