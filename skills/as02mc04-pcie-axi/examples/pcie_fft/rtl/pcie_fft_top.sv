`timescale 1ns/1ps
module pcie_fft_top (
    input wire pcie_refclk_p, pcie_refclk_n, pcie_perstn,
    input wire [7:0] pcie_rxp, pcie_rxn,
`ifndef TANDEM_PCIE
    output wire [6:0] led,
`endif
    output wire [7:0] pcie_txp, pcie_txn
);
    wire refclk, refclk_gt, clk, resetn, link_up;
    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) refclk_buf (
        .I(pcie_refclk_p), .IB(pcie_refclk_n), .CEB(1'b0),
        .O(refclk_gt), .ODIV2(refclk));

    wire [255:0] h2c_data, c2h_data;
    wire [31:0] h2c_keep, c2h_keep;
    wire h2c_last, h2c_valid, h2c_ready, c2h_last, c2h_valid, c2h_ready;
`ifdef TANDEM_PCIE
    wire perstn_buf;
    IBUF reset_buf (.I(pcie_perstn), .O(perstn_buf));
    `include "id.svh"
`else
    wire perstn_buf = pcie_perstn;
`endif
    pcie_bridge bridge (
`ifdef TANDEM_PCIE
        .cap_req(), .cap_gnt(1'b1), .cap_rel(1'b0), .mcap_design_switch(),
        .m_axil_awaddr(), .m_axil_awprot(), .m_axil_awvalid(awvalid), .m_axil_awready(!aw_seen),
        .m_axil_wdata(), .m_axil_wstrb(), .m_axil_wvalid(wvalid), .m_axil_wready(!w_seen),
        .m_axil_bresp(2'b10), .m_axil_bvalid(bvalid), .m_axil_bready(bready),
        .m_axil_araddr(), .m_axil_arprot(), .m_axil_arvalid(arvalid), .m_axil_arready(!rvalid),
        .m_axil_rdata(32'h46465431), .m_axil_rresp(2'b00), .m_axil_rvalid(rvalid), .m_axil_rready(rready),
`endif
        .sys_clk(refclk), .sys_clk_gt(refclk_gt), .sys_rst_n(perstn_buf),
        .pci_exp_rxp(pcie_rxp), .pci_exp_rxn(pcie_rxn),
        .pci_exp_txp(pcie_txp), .pci_exp_txn(pcie_txn),
        .axi_aclk(clk), .axi_aresetn(resetn), .user_lnk_up(link_up),
        .usr_irq_req(1'b0), .usr_irq_ack(), .msi_enable(), .msi_vector_width(),
        .cfg_mgmt_addr(19'b0), .cfg_mgmt_write(1'b0), .cfg_mgmt_write_data(32'b0),
        .cfg_mgmt_byte_enable(4'b0), .cfg_mgmt_read(1'b0),
        .cfg_mgmt_read_data(), .cfg_mgmt_read_write_done(),
        .m_axis_h2c_tdata_0(h2c_data), .m_axis_h2c_tkeep_0(h2c_keep),
        .m_axis_h2c_tlast_0(h2c_last), .m_axis_h2c_tvalid_0(h2c_valid),
        .m_axis_h2c_tready_0(h2c_ready),
        .s_axis_c2h_tdata_0(c2h_data), .s_axis_c2h_tkeep_0(c2h_keep),
        .s_axis_c2h_tlast_0(c2h_last), .s_axis_c2h_tvalid_0(c2h_valid),
        .s_axis_c2h_tready_0(c2h_ready)
    );

    wire error, busy;
    fft_stream datapath (
        .clk, .resetn, .h2c_data, .h2c_keep, .h2c_last, .h2c_valid, .h2c_ready,
        .c2h_data, .c2h_keep, .c2h_last, .c2h_valid, .c2h_ready, .error, .busy
    );
`ifndef TANDEM_PCIE
    reg [2:0] frames;
    always @(posedge clk)
        if (!resetn) frames <= 0;
        else if (c2h_valid && c2h_ready && c2h_last) frames <= frames + 1'b1;
    assign led = {frames, error, busy, resetn, link_up};
`endif
endmodule
