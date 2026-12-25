// Keep XDMA's own registers in BAR2. BAR0 only identifies this build.
// No input sample, result or FFT command passes through this interface.
wire awvalid, wvalid, bready, arvalid, rready;
reg aw_seen, w_seen, rvalid;
wire bvalid = aw_seen && w_seen;
always @(posedge clk) begin
    if (!resetn) begin
        aw_seen <= 0;
        w_seen <= 0;
        rvalid <= 0;
    end else begin
        if (awvalid) aw_seen <= 1;
        if (wvalid) w_seen <= 1;
        if (bvalid && bready) begin
            aw_seen <= 0;
            w_seen <= 0;
        end
        if (rvalid && rready) rvalid <= 0;
        else if (arvalid) rvalid <= 1;
    end
end
