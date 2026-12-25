`timescale 1ns/1ps
module shell_regs (
 input wire clk,resetn,link_up,
 input wire [31:0] s_axi_awaddr,input wire s_axi_awvalid,output wire s_axi_awready,
 input wire [31:0] s_axi_wdata,input wire [3:0] s_axi_wstrb,input wire s_axi_wvalid,output wire s_axi_wready,
 output reg [1:0] s_axi_bresp,output reg s_axi_bvalid,input wire s_axi_bready,
 input wire [31:0] s_axi_araddr,input wire s_axi_arvalid,output wire s_axi_arready,
 output reg [31:0] s_axi_rdata,output reg [1:0] s_axi_rresp,output reg s_axi_rvalid,input wire s_axi_rready,
 output wire [6:0] leds,
 input wire icap_avail,icap_done,icap_error,icap_ready,
 output wire icap_we,output wire [31:0] icap_data,input wire [127:0] shell_id, input wire [31:0] vpd_mirror,
 output wire user_resetn,output reg user_wr,user_rd,output reg [9:0] user_addr,
 output reg [31:0] user_wdata,output reg [3:0] user_wstrb,
 input wire [31:0] user_rdata,input wire [6:0] user_led
);
 reg aw_pending,w_pending;
 reg [31:0] awaddr,wdata;
 reg [3:0] wstrb;
 // Retain isolation across a PCIe reset during a partial transfer.
 reg isolated=0,done_sticky,error_sticky;
 reg user_read_pending;
 wire busy=!icap_ready || icap_we;
 reg [31:0] words,cycles;
 reg [7:0] ready_wait;
 wire read_fire=s_axi_arvalid && s_axi_arready;
 wire read_user=read_fire && s_axi_araddr>=32'h100 && s_axi_araddr<32'h500 && s_axi_araddr[1:0]==0;
 wire write_candidate=aw_pending && w_pending && !s_axi_bvalid && !read_user && !user_read_pending;
 wire wait_ready=awaddr==12 && wstrb==15 && isolated && !error_sticky && !icap_error && icap_avail && !icap_ready;
 wire write_fire=write_candidate && (!wait_ready || ready_wait==127);
 wire write_user=write_fire && awaddr>=32'h100 && awaddr<32'h500 && awaddr[1:0]==0;
 assign s_axi_awready=resetn && !aw_pending && !s_axi_bvalid;
 assign s_axi_wready=resetn && !w_pending && !s_axi_bvalid;
 assign s_axi_arready=resetn && !s_axi_rvalid && !user_read_pending;
 assign user_resetn=resetn && !isolated && !icap_error;
 assign leds=user_resetn ? user_led : 7'b0;
 // Transfer is accepted only on a ready cycle. Invalid writes receive SLVERR.
 assign icap_we=resetn && write_fire && awaddr==12 && wstrb==15 && isolated && !error_sticky && !icap_error && icap_avail && icap_ready;
 assign icap_data=wdata;
 always @(posedge clk) begin
  if(!resetn) begin
   aw_pending<=0;w_pending<=0;awaddr<=0;wdata<=0;wstrb<=0;
   s_axi_bresp<=0;s_axi_bvalid<=0;s_axi_rdata<=0;s_axi_rresp<=0;s_axi_rvalid<=0;
   user_read_pending<=0;user_wr<=0;user_rd<=0;user_addr<=0;user_wdata<=0;user_wstrb<=0;
   ready_wait<=0;done_sticky<=0;error_sticky<=0;words<=0;cycles<=0;
  end else begin
   cycles<=cycles+1;
   user_wr<=0;user_rd<=0;
   if(user_read_pending) begin
    user_read_pending<=0;s_axi_rvalid<=1;
    s_axi_rdata<=user_resetn ? user_rdata : 0;
    s_axi_rresp<=user_resetn ? 0 : 2;
   end
   if(write_candidate && wait_ready && ready_wait!=127) ready_wait<=ready_wait+1;
   else ready_wait<=0;
   if(icap_done && isolated && words!=0) begin done_sticky<=1;end
   if(icap_error) begin error_sticky<=1;isolated<=1;end
   if(s_axi_awvalid && s_axi_awready) begin awaddr<=s_axi_awaddr;aw_pending<=1;end
   if(s_axi_wvalid && s_axi_wready) begin wdata<=s_axi_wdata;wstrb<=s_axi_wstrb;w_pending<=1;end
   if(s_axi_bvalid && s_axi_bready) s_axi_bvalid<=0;
   if(write_fire) begin
    aw_pending<=0;w_pending<=0;s_axi_bvalid<=1;s_axi_bresp<=0;
    if(awaddr[1:0]!=0) s_axi_bresp<=2;
    else if(write_user) begin
     if(!user_resetn) s_axi_bresp<=2;
     else begin user_wr<=1;user_addr<=awaddr-32'h100;user_wdata<=wdata;user_wstrb<=wstrb;end
    end
    else case(awaddr)
     8: if(wstrb[0] && wdata==1) begin
      isolated<=1;words<=0;cycles<=0;done_sticky<=0;error_sticky<=icap_error;
     end else if(wstrb[0] && wdata==2 && isolated && done_sticky && !error_sticky && !icap_error && !busy) isolated<=0;
     else s_axi_bresp<=2;
     12: if(icap_we) begin words<=words+1;end
     else begin s_axi_bresp<=2;error_sticky<=1;isolated<=1;end
     default:s_axi_bresp<=2;
    endcase
   end
   if(s_axi_rvalid && s_axi_rready) s_axi_rvalid<=0;
   if(read_fire) begin
    s_axi_rvalid<=1;s_axi_rresp<=0;s_axi_rdata<=0;
    if(s_axi_araddr[1:0]!=0) s_axi_rresp<=2;
    else if(s_axi_araddr>=64 && s_axi_araddr<144) s_axi_rdata<=vpd_mirror;
    else if(read_user) begin
     if(user_resetn) begin
      user_read_pending<=1;s_axi_rvalid<=0;user_rd<=1;user_addr<=s_axi_araddr-32'h100;
     end else s_axi_rresp<=2;
    end else case(s_axi_araddr)
     0:s_axi_rdata<=32'h44465831;
     4:s_axi_rdata<={26'b0,error_sticky,done_sticky,busy,icap_avail,isolated,link_up};
     8:s_axi_rdata<={31'b0,isolated};
     16:s_axi_rdata<=words;
     20:s_axi_rdata<=cycles;
     32:s_axi_rdata<=shell_id[31:0];
     36:s_axi_rdata<=shell_id[63:32];
     40:s_axi_rdata<=shell_id[95:64];
     44:s_axi_rdata<=shell_id[127:96];
     default:s_axi_rresp<=2;
    endcase
   end
  end
 end
endmodule
