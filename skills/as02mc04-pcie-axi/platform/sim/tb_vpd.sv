`timescale 1ns/1ps
module tb_vpd;
reg clk=0;
always #5 clk=~clk;
reg resetn=0, cfg_ext_read_received=0, cfg_ext_write_received=0;
reg [9:0] cfg_ext_register_number=0;
reg [7:0] cfg_ext_function_number=0;
reg [31:0] cfg_ext_write_data=0;
reg [3:0] cfg_ext_write_byte_enable=0;
wire [31:0] cfg_ext_read_data;
wire cfg_ext_read_data_valid;
reg [4:0] mirror_word=0;
wire [31:0] mirror_data;
masw_vpd dut(.*);
task automatic wr(input [9:0] regno,input [31:0] value,input [3:0] be);
begin
 @(negedge clk); cfg_ext_register_number=regno; cfg_ext_write_data=value;
 cfg_ext_write_byte_enable=be; cfg_ext_write_received=1;
 @(negedge clk); cfg_ext_write_received=0;
end endtask
task automatic rd(input [9:0] regno,input bit valid,input [31:0] expected);
begin
 @(negedge clk); cfg_ext_register_number=regno; cfg_ext_read_received=1;
 @(negedge clk);
 if(cfg_ext_read_data_valid !== valid) $fatal(1,"valid reg %h",regno);
 if(valid && cfg_ext_read_data !== expected) $fatal(1,"data reg %h got %h expected %h",regno,cfg_ext_read_data,expected);
 cfg_ext_read_received=0;
 @(negedge clk); if(cfg_ext_read_data_valid) $fatal(1,"valid stuck");
end endtask
integer i,checksum;
reg [31:0] word_data;
initial begin
 repeat(3) @(negedge clk); resetn=1;
 rd(10'h2c,1,32'h00000003);
 rd(10'h2b,0,0);
 rd(10'h2e,1,0);
 rd(10'h120,1,0);
 cfg_ext_function_number=1;
 wr(10'h2c,32'h00000000,4'hc);
 rd(10'h2c,0,0);
 cfg_ext_function_number=0;
 rd(10'h2c,1,32'h00000003);
 wr(10'h2c,32'h00000000,4'hc);
 rd(10'h2c,1,32'h80000003);
 rd(10'h2d,1,32'h6d001582);
 // Long gaps between accesses leave both completion and data intact.
 repeat(50) @(negedge clk);
 rd(10'h2d,1,32'h6d001582);
 // Writes to data/capability bytes cannot alter ROM or capability header.
 wr(10'h2d,32'hdeadbeef,4'hf);
 wr(10'h2c,32'hffffffff,4'h3);
 rd(10'h2d,1,32'h6d001582);
 rd(10'h2c,1,32'h80000003);
 // Independently enabled address bytes, with no read launch on byte 2.
 wr(10'h2c,32'h00100000,4'h4);
 rd(10'h2c,1,32'h80100003);
 rd(10'h2d,1,32'h6d001582);
 wr(10'h2c,32'h00000000,4'h8);
 rd(10'h2c,1,32'h80100003);
 // Attempted VPD write finishes with F=0 and never modifies contents.
 wr(10'h2c,32'h80000000,4'hc);
 rd(10'h2c,1,32'h00000003);
 wr(10'h2c,32'h00000000,4'hc);
 rd(10'h2d,1,32'h6d001582);
 checksum=0;
 for(i=0;i<80;i=i+4) begin
   mirror_word=i>>2;
   wr(10'h2c,i<<16,4'hc);
   @(negedge clk); cfg_ext_register_number=10'h2d; cfg_ext_read_received=1;
   @(negedge clk);
   if(!cfg_ext_read_data_valid) $fatal(1,"missing stream read");
   word_data=cfg_ext_read_data;
   if(word_data!==mirror_data) $fatal(1,"VPD mirror differs");
   cfg_ext_read_received=0;
   for(integer j=0;j<4;j=j+1) begin
     if(i+j<77) checksum=(checksum+((word_data>>(8*j))&255))&255;
     if(i+j==77 && ((word_data>>(8*j))&255)!=8'h78) $fatal(1,"missing end tag");
   end
 end
 if(checksum!=0) $fatal(1,"RV checksum %h",checksum);
 // Out of range reads return erased ROM bytes.
 wr(10'h2c,32'h10000000,4'hc); rd(10'h2d,1,32'hffffffff);
 resetn=0; @(negedge clk); resetn=1; rd(10'h2c,1,32'h00000003);
 $display("PASS: VPD requests, function/address filtering, idle gaps, byte enables, ROM writes, checksum and reset");
 $finish;
end
initial begin #100000; $fatal(1,"timeout"); end
endmodule
