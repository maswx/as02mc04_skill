`timescale 1ns/1ps
module tb;
    reg clk = 0;
    always #2 clk = ~clk;
    reg resetn = 0, wr = 0, rd = 0;
    reg [9:0] addr = 0;
    reg [31:0] wdata = 0;
    reg [3:0] wstrb = 15;
    wire [31:0] rdata;
    wire [6:0] led;
    user_top dut(.*);

    task put(input [9:0] off, input [31:0] value, input [3:0] mask);
        @(negedge clk);
        wr = 1; addr = off; wdata = value; wstrb = mask;
        @(negedge clk);
        wr = 0;
    endtask

    task expect_word(input [9:0] off, input [31:0] expected);
        rd = 1; addr = off;
        #1;
        if (rdata !== expected)
            $fatal(1, "offset %h expected %h got %h", off, expected, rdata);
        @(negedge clk);
        rd = 0;
    endtask

    task vector(input [31:0] a, b);
        put(4, a, 15);
        put(8, b, 15);
        repeat (3) @(negedge clk);
        expect_word(12, a*b);
    endtask

    initial begin
        // Allow 100 ns for the netlist model global reset.
        repeat (30) @(negedge clk);
        resetn = 1;
        expect_word(0, 32'h4d554c31);
        vector(0, 0);
        vector('1, '1);
        vector(32'h80000000, 2);
        vector(32'h12345678, 32'hdeadbeef);
        for (integer i = 0; i < 100; i = i+1) vector($urandom, $urandom);
        put(4, 32'h11223344, 15);
        put(4, 32'haabbccdd, 5);
        expect_word(4, 32'h11bb33dd);
        resetn = 0;
        repeat (2) @(negedge clk);
        expect_word(12, 0);
        $display("PASS: MUL1 ID, 104 vectors, byte strobes, reset");
        $finish;
    end
endmodule
