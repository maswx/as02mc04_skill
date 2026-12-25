`timescale 1ns/1ps
module tb_shell;
 reg clk=0;always #2 clk=~clk;
 reg resetn=0;
 reg [31:0] awaddr=0,wdata=0,araddr=0;
 reg [3:0] wstrb=15;
 reg awvalid=0,wvalid=0,arvalid=0;
 wire awready,wready,arready,bvalid,rvalid;
 wire [1:0] bresp,rresp;
 wire [31:0] rdata;
 wire [6:0] leds,user_led;
 reg avail=1,done=0,error=0,ready=1;
 wire we;wire [31:0] data;
 wire urst,wr,rd;wire [9:0] addr;wire [31:0] ud,ur;wire [3:0] us;
 integer submitted=0;
 reg [31:0] last_word;
 always @(posedge clk) if(we) begin submitted<=submitted+1;last_word<=data;end
 shell_regs dut(.clk(clk),.resetn(resetn),.link_up(1'b1),
 .s_axi_awaddr(awaddr),.s_axi_awvalid(awvalid),.s_axi_awready(awready),
 .s_axi_wdata(wdata),.s_axi_wstrb(wstrb),.s_axi_wvalid(wvalid),.s_axi_wready(wready),
 .s_axi_bresp(bresp),.s_axi_bvalid(bvalid),.s_axi_bready(1'b1),
 .s_axi_araddr(araddr),.s_axi_arvalid(arvalid),.s_axi_arready(arready),
 .s_axi_rdata(rdata),.s_axi_rresp(rresp),.s_axi_rvalid(rvalid),.s_axi_rready(1'b1),
 .leds(leds),.icap_avail(avail),.icap_done(done),.icap_error(error),.icap_ready(ready),
 .icap_we(we),.icap_data(data),.vpd_mirror(32'h6d001582),.shell_id(128'h112233445566778899aabbccddeeff00),
 .user_resetn(urst),.user_wr(wr),.user_rd(rd),.user_addr(addr),.user_wdata(ud),.user_wstrb(us),.user_rdata(ur),.user_led(user_led));
 user_top rm(.clk(clk),.resetn(urst),.wr(wr),.rd(rd),.addr(addr),.wdata(ud),.wstrb(us),.rdata(ur),.led(user_led));
 task write_reg(input [31:0] a,input [31:0] d,input [1:0] response);
 begin
  @(negedge clk);awaddr=a;awvalid=1;
  do @(posedge clk); while(!awready);
  @(negedge clk);awvalid=0;
  repeat(2) @(negedge clk);
  wdata=d;wvalid=1;
  do @(posedge clk); while(!wready);
  @(negedge clk);wvalid=0;
  while(!bvalid) @(negedge clk);
  if(bresp!==response) $fatal(1,"write %h response %h expected %h",a,bresp,response);
 end endtask
 task read_reg(input [31:0] a,input [31:0] expected,input [1:0] response);
 begin
  @(negedge clk);araddr=a;arvalid=1;
  do @(posedge clk);while(!arready);
  @(negedge clk);arvalid=0;
  while(!rvalid) @(negedge clk);
  if(rresp!==response || rdata!==expected) $fatal(1,"read %h got %h/%h expected %h/%h",a,rdata,rresp,expected,response);
 end endtask
 initial begin
  #100000;$fatal(1,"timeout");
 end
 initial begin
  repeat(5) @(negedge clk);resetn=1;
  read_reg(0,32'h44465831,0);
  read_reg(64,32'h6d001582,0);
  write_reg(64,0,2);
  read_reg(32,32'hddeeff00,0);
`ifdef XOR_RM
  read_reg(256,32'h584f5231,0);
`elsif SUB_RM
  read_reg(256,32'h53554231,0);
`else
  read_reg(256,32'h41444431,0);
`endif
  write_reg(260,32'h17,0);write_reg(264,32'h0b,0);
`ifdef XOR_RM
  read_reg(268,32'h1c,0);
`elsif SUB_RM
  read_reg(268,32'h0c,0);
`else
  read_reg(268,32'h22,0);
`endif
  wstrb=1;write_reg(260,32'h44,0);wstrb=15;read_reg(260,32'h44,0);
  write_reg(8,1,0);read_reg(256,0,2);
  if(leds!==0 || urst!==0) $fatal(1,"isolation failed");
  write_reg(8,2,2);
  // A PCIe reset during a partial transfer must not expose an invalid slot.
  @(negedge clk); resetn=0; repeat(3) @(negedge clk); resetn=1;
  read_reg(8,1,0);
  @(negedge clk); done=1; @(negedge clk); done=0;
  write_reg(8,2,2);
  ready=0;
  fork
   begin repeat(25) @(negedge clk);ready=1;end
   begin write_reg(12,32'haa995566,0);end
  join
  read_reg(16,1,0);
  if(submitted!=1 || last_word!==32'haa995566) $fatal(1,"ICAP transfer mismatch");
  @(negedge clk);done=1;@(negedge clk);done=0;
  write_reg(8,2,0);read_reg(260,0,0);
  write_reg(8,1,0);ready=0;write_reg(12,32'hdeadbeef,2);
  read_reg(4,32'h2f,0);read_reg(16,0,0);
  if(submitted!=1) $fatal(1,"unexpected ICAP transfer");
  write_reg(8,2,2);write_reg(8,1,0);ready=1;
  error=1;repeat(2) @(negedge clk);error=0;
  read_reg(4,32'h27,0);write_reg(12,0,2);
  $display("PASS shell/RM registers, isolation, ready wait/timeout, ICAP word and error handling");$finish;
 end
endmodule
