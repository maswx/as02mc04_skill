(* black_box *) module user_top(
    input wire clk, resetn, wr, rd, input wire [9:0] addr,
    input wire [31:0] wdata, input wire [3:0] wstrb,
    output wire [31:0] rdata, output wire [6:0] led
);
endmodule
