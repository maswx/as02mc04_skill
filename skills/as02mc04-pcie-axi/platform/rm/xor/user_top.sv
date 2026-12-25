`timescale 1ns/1ps
module user_top(input wire clk,resetn,wr,rd,input wire [9:0] addr,
 input wire [31:0] wdata,input wire [3:0] wstrb,
 output reg [31:0] rdata,output wire [6:0] led);
 reg [31:0] a,b;
 wire [31:0] result=a ^ b;
 integer lane;
 assign led=result[6:0];
 always @(posedge clk) begin
  if(!resetn) begin a<=0;b<=0;end
  else if(wr) for(lane=0;lane<4;lane=lane+1) if(wstrb[lane]) begin
   if(addr==4) a[lane*8+:8]<=wdata[lane*8+:8];
   if(addr==8) b[lane*8+:8]<=wdata[lane*8+:8];
  end
 end
 always @* begin
  rdata=0;
  case(addr)
   0:rdata=32'h584f5231;
   4:rdata=a;
   8:rdata=b;
   12:rdata=result;
   default:rdata=0;
  endcase
 end
endmodule
