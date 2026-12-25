`timescale 1ns/1ps
// Read-only PCI VPD, PCI Local Bus Specification VPD access protocol.
// cfg_ext_register_number is a DWORD address (AMD PG213).
// No ready/stall input exists: return each request in one user clock.
module masw_vpd #(
    parameter [7:0] CAP_BYTE = 8'hb0,
    parameter [7:0] NEXT_BYTE = 8'h00
)(
    input wire clk, input wire resetn,
    input wire [4:0] mirror_word, output wire [31:0] mirror_data,
    input wire cfg_ext_read_received,
    input wire cfg_ext_write_received,
    input wire [9:0] cfg_ext_register_number,
    input wire [7:0] cfg_ext_function_number,
    input wire [31:0] cfg_ext_write_data,
    input wire [3:0] cfg_ext_write_byte_enable,
    output reg [31:0] cfg_ext_read_data,
    output reg cfg_ext_read_data_valid
);
    localparam [9:0] CAP_DWORD = {4'b0, CAP_BYTE[7:2]};
    reg [14:0] address;
    reg complete;
    reg [31:0] data;
    reg [14:0] merged_address;
    function automatic [7:0] vpd_byte(input [14:0] index);
        begin
        case(index)
            15'd0: vpd_byte = 8'h82;
            15'd1: vpd_byte = 8'h15;
            15'd2: vpd_byte = 8'h00;
            15'd3: vpd_byte = 8'h6d;
            15'd4: vpd_byte = 8'h61;
            15'd5: vpd_byte = 8'h73;
            15'd6: vpd_byte = 8'h77;
            15'd7: vpd_byte = 8'h20;
            15'd8: vpd_byte = 8'h46;
            15'd9: vpd_byte = 8'h50;
            15'd10: vpd_byte = 8'h47;
            15'd11: vpd_byte = 8'h41;
            15'd12: vpd_byte = 8'h20;
            15'd13: vpd_byte = 8'h41;
            15'd14: vpd_byte = 8'h63;
            15'd15: vpd_byte = 8'h63;
            15'd16: vpd_byte = 8'h65;
            15'd17: vpd_byte = 8'h6c;
            15'd18: vpd_byte = 8'h65;
            15'd19: vpd_byte = 8'h72;
            15'd20: vpd_byte = 8'h61;
            15'd21: vpd_byte = 8'h74;
            15'd22: vpd_byte = 8'h6f;
            15'd23: vpd_byte = 8'h72;
            15'd24: vpd_byte = 8'h90;
            15'd25: vpd_byte = 8'h32;
            15'd26: vpd_byte = 8'h00;
            15'd27: vpd_byte = 8'h50;
            15'd28: vpd_byte = 8'h4e;
            15'd29: vpd_byte = 8'h0d;
            15'd30: vpd_byte = 8'h4d;
            15'd31: vpd_byte = 8'h41;
            15'd32: vpd_byte = 8'h53;
            15'd33: vpd_byte = 8'h57;
            15'd34: vpd_byte = 8'h2d;
            15'd35: vpd_byte = 8'h4b;
            15'd36: vpd_byte = 8'h55;
            15'd37: vpd_byte = 8'h33;
            15'd38: vpd_byte = 8'h50;
            15'd39: vpd_byte = 8'h2d;
            15'd40: vpd_byte = 8'h30;
            15'd41: vpd_byte = 8'h30;
            15'd42: vpd_byte = 8'h31;
            15'd43: vpd_byte = 8'h53;
            15'd44: vpd_byte = 8'h4e;
            15'd45: vpd_byte = 8'h0c;
            15'd46: vpd_byte = 8'h4d;
            15'd47: vpd_byte = 8'h41;
            15'd48: vpd_byte = 8'h53;
            15'd49: vpd_byte = 8'h57;
            15'd50: vpd_byte = 8'h30;
            15'd51: vpd_byte = 8'h30;
            15'd52: vpd_byte = 8'h30;
            15'd53: vpd_byte = 8'h30;
            15'd54: vpd_byte = 8'h30;
            15'd55: vpd_byte = 8'h30;
            15'd56: vpd_byte = 8'h30;
            15'd57: vpd_byte = 8'h31;
            15'd58: vpd_byte = 8'h4d;
            15'd59: vpd_byte = 8'h4e;
            15'd60: vpd_byte = 8'h04;
            15'd61: vpd_byte = 8'h6d;
            15'd62: vpd_byte = 8'h61;
            15'd63: vpd_byte = 8'h73;
            15'd64: vpd_byte = 8'h77;
            15'd65: vpd_byte = 8'h56;
            15'd66: vpd_byte = 8'h30;
            15'd67: vpd_byte = 8'h05;
            15'd68: vpd_byte = 8'h31;
            15'd69: vpd_byte = 8'h2e;
            15'd70: vpd_byte = 8'h30;
            15'd71: vpd_byte = 8'h2e;
            15'd72: vpd_byte = 8'h30;
            15'd73: vpd_byte = 8'h52;
            15'd74: vpd_byte = 8'h56;
            15'd75: vpd_byte = 8'h01;
            15'd76: vpd_byte = 8'h5d;
            15'd77: vpd_byte = 8'h78;
            default: vpd_byte = 8'hff;
        endcase
        end
    endfunction
    function automatic [31:0] vpd_word(input [14:0] index);
        begin
            vpd_word = {vpd_byte(index + 15'd3), vpd_byte(index + 15'd2),
                        vpd_byte(index + 15'd1), vpd_byte(index)};
        end
    endfunction
    // Read-only view of exactly the same bytes for passthrough hosts
    // that virtualize the configuration header.
    assign mirror_data = vpd_word({8'b0, mirror_word, 2'b00});
    always @* begin
        merged_address = address;
        if (cfg_ext_write_byte_enable[2]) merged_address[7:0] = cfg_ext_write_data[23:16];
        if (cfg_ext_write_byte_enable[3]) merged_address[14:8] = cfg_ext_write_data[30:24];
    end
    always @(posedge clk) begin
        if (!resetn) begin
            address <= 0;
            complete <= 0;
            data <= 0;
            cfg_ext_read_data <= 0;
            cfg_ext_read_data_valid <= 0;
        end else begin
            cfg_ext_read_data_valid <= 0;
            if (cfg_ext_function_number == 0) begin
                if (cfg_ext_write_received && cfg_ext_register_number == CAP_DWORD) begin
                    address <= merged_address;
                    // F=0 initiates a read. F=1 attempts a write, ignored by ROM.
                    // A low-byte-only address update does not launch an operation.
                    if (cfg_ext_write_byte_enable[3]) begin
                        if (!cfg_ext_write_data[31]) begin
                            data <= vpd_word(merged_address);
                            complete <= 1;
                        end else complete <= 0;
                    end
                end
                if (cfg_ext_read_received) begin
                    if (cfg_ext_register_number == CAP_DWORD) begin
                        cfg_ext_read_data <= {complete, address, NEXT_BYTE, 8'h03};
                        cfg_ext_read_data_valid <= 1;
                    end else if (cfg_ext_register_number == CAP_DWORD + 10'd1) begin
                        cfg_ext_read_data <= data;
                        cfg_ext_read_data_valid <= 1;
                    end else if ((cfg_ext_register_number >= 10'h2c && cfg_ext_register_number <= 10'h3f) ||
                                 cfg_ext_register_number >= 10'h120) begin
                        // Answer unimplemented user-space registers with zero.
                        cfg_ext_read_data <= 0;
                        cfg_ext_read_data_valid <= 1;
                    end
                end
            end
        end
    end
endmodule
