`timescale 1ns/1ps
// Fixed-shell register interface. Local offsets (BAR0 offsets add 0x100):
// 0x00 ID (RO), 0x04 operand A (RW), 0x08 operand B (RW), 0x0c result (RO).
// Operand writes honor byte strobes. Result updates three clocks after
// an operand write (input/product/sum pipeline in multiply_ip).
// No start/ack is required; operands and result settle before PCIe readback.
module user_top(input wire clk,resetn,wr,rd,input wire [9:0] addr,
 input wire [31:0] wdata,input wire [3:0] wstrb,
 output reg [31:0] rdata,output wire [6:0] led);
 reg [31:0] a,b;
 wire [31:0] result;
 integer lane;
 multiply_ip ip(.clk(clk),.resetn(resetn),.a(a),.b(b),.result(result));
 assign led=result[6:0];
 always @(posedge clk) begin
  if(!resetn) begin a<=0;b<=0;end
  else if(wr) for(lane=0;lane<4;lane=lane+1) if(wstrb[lane]) begin
   if(addr==10'h004) a[lane*8+:8]<=wdata[lane*8+:8];
   if(addr==10'h008) b[lane*8+:8]<=wdata[lane*8+:8];
  end
 end
 always @* begin
  rdata=0;
  case(addr)
   10'h000:rdata=32'h4d554c31;
   10'h004:rdata=a;
   10'h008:rdata=b;
   10'h00c:rdata=result;
   default:rdata=0;
  endcase
 end
endmodule
