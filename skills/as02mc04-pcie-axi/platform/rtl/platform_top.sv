`timescale 1ns/1ps
module platform_top #(parameter [127:0] SHELL_ID=0) (
    input wire pcie_refclk_p, pcie_refclk_n, pcie_perstn,
    input wire [7:0] pcie_rxp, pcie_rxn,
    output wire [7:0] pcie_txp, pcie_txn,
    output wire [6:0] led
);
    wire refclk, refclk_gt, clk, resetn, link_up;
    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) refclk_buf (
        .I(pcie_refclk_p), .IB(pcie_refclk_n), .CEB(1'b0),
        .O(refclk_gt), .ODIV2(refclk));
    wire [31:0] awaddr, wdata, araddr, rdata;
    wire [3:0] wstrb;
    wire [1:0] bresp, rresp;
    wire awvalid, awready, wvalid, wready, bvalid, bready;
    wire arvalid, arready, rvalid, rready;
    wire cfg_ext_read_received, cfg_ext_write_received, cfg_ext_read_data_valid;
    wire [9:0] cfg_ext_register_number;
    wire [7:0] cfg_ext_function_number;
    wire [31:0] cfg_ext_write_data, cfg_ext_read_data, vpd_mirror;
    wire [3:0] cfg_ext_write_byte_enable;
    masw_vpd product_data (
        .cfg_ext_read_received(cfg_ext_read_received),
        .cfg_ext_write_received(cfg_ext_write_received),
        .cfg_ext_register_number(cfg_ext_register_number),
        .cfg_ext_function_number(cfg_ext_function_number),
        .cfg_ext_write_data(cfg_ext_write_data),
        .cfg_ext_write_byte_enable(cfg_ext_write_byte_enable),
        .cfg_ext_read_data(cfg_ext_read_data),
        .cfg_ext_read_data_valid(cfg_ext_read_data_valid),
        .clk(clk), .resetn(resetn), .mirror_word(araddr[6:2] - 5'd16),
        .mirror_data(vpd_mirror)
    );
    pcie_bridge bridge (
        .cfg_ext_read_received(cfg_ext_read_received),
        .cfg_ext_write_received(cfg_ext_write_received),
        .cfg_ext_register_number(cfg_ext_register_number),
        .cfg_ext_function_number(cfg_ext_function_number),
        .cfg_ext_write_data(cfg_ext_write_data),
        .cfg_ext_write_byte_enable(cfg_ext_write_byte_enable),
        .cfg_ext_read_data(cfg_ext_read_data),
        .cfg_ext_read_data_valid(cfg_ext_read_data_valid),
        .sys_clk(refclk), .sys_clk_gt(refclk_gt), .sys_rst_n(pcie_perstn),
        .pci_exp_rxp(pcie_rxp), .pci_exp_rxn(pcie_rxn),
        .pci_exp_txp(pcie_txp), .pci_exp_txn(pcie_txn),
        .axi_aclk(clk), .axi_aresetn(resetn), .user_lnk_up(link_up),
        .usr_irq_req(1'b0), .usr_irq_ack(), .msi_enable(), .msi_vector_width(),
        .cfg_mgmt_addr(19'b0), .cfg_mgmt_write(1'b0), .cfg_mgmt_write_data(32'b0),
        .cfg_mgmt_byte_enable(4'b0), .cfg_mgmt_read(1'b0),
        .cfg_mgmt_read_data(), .cfg_mgmt_read_write_done(),
        .s_axis_c2h_tdata_0(256'b0), .s_axis_c2h_tkeep_0(32'b0),
        .s_axis_c2h_tlast_0(1'b0), .s_axis_c2h_tvalid_0(1'b0), .s_axis_c2h_tready_0(),
        .m_axis_h2c_tdata_0(), .m_axis_h2c_tkeep_0(), .m_axis_h2c_tlast_0(),
        .m_axis_h2c_tvalid_0(), .m_axis_h2c_tready_0(1'b1),
        .m_axil_awaddr(awaddr), .m_axil_awprot(), .m_axil_awvalid(awvalid), .m_axil_awready(awready),
        .m_axil_wdata(wdata), .m_axil_wstrb(wstrb), .m_axil_wvalid(wvalid), .m_axil_wready(wready),
        .m_axil_bresp(bresp), .m_axil_bvalid(bvalid), .m_axil_bready(bready),
        .m_axil_araddr(araddr), .m_axil_arprot(), .m_axil_arvalid(arvalid), .m_axil_arready(arready),
        .m_axil_rdata(rdata), .m_axil_rresp(rresp), .m_axil_rvalid(rvalid), .m_axil_rready(rready)
    );
    wire avail, done, fault, ready, we;
    wire [31:0] data;
    icap_port loader (.clk(clk), .resetn(resetn), .we(we), .data(data),
        .avail(avail), .done(done), .fault(fault), .ready(ready));

    wire user_resetn, wr, rd;
    wire [9:0] addr;
    wire [31:0] uwdata, urdata;
    wire [3:0] uwstrb;
    wire [6:0] uled;
    user_top slot (.clk(clk), .resetn(user_resetn), .wr(wr), .rd(rd),
        .addr(addr), .wdata(uwdata), .wstrb(uwstrb), .rdata(urdata), .led(uled));
    shell_regs control (
        .shell_id(SHELL_ID), .vpd_mirror(vpd_mirror), .icap_avail(avail), .icap_done(done), .icap_error(fault),
        .icap_ready(ready), .icap_we(we), .icap_data(data),
        .user_resetn(user_resetn), .user_wr(wr), .user_rd(rd), .user_addr(addr),
        .user_wdata(uwdata), .user_wstrb(uwstrb), .user_rdata(urdata), .user_led(uled),
        .clk(clk), .resetn(resetn), .link_up(link_up), .leds(led),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );
endmodule
