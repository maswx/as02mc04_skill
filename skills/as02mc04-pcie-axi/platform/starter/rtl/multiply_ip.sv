`timescale 1ns/1ps
// Unsigned multiplication modulo 2^32. Three pipeline stages, one result
// per cycle. Keep the 16-bit cross-product sum out of the DSP cascade.
module multiply_ip (
    input wire clk, resetn,
    input wire [31:0] a, b,
    output wire [31:0] result
);
    reg [31:0] a_q, b_q;
    reg [31:0] low_low;
    reg [15:0] low_high, high_low;
    always @(posedge clk) begin
        if (!resetn) begin
            a_q <= 0;
            b_q <= 0;
            low_low <= 0;
            low_high <= 0;
            high_low <= 0;
        end else begin
            a_q <= a;
            b_q <= b;
            low_low <= a_q[15:0] * b_q[15:0];
            low_high <= a_q[15:0] * b_q[31:16];
            high_low <= a_q[31:16] * b_q[15:0];
        end
    end

    (* keep_hierarchy = "yes" *)
    mul_sum sum(.clk(clk), .resetn(resetn), .low_low(low_low),
                .low_high(low_high), .high_low(high_low), .result(result));
endmodule

(* use_dsp = "no" *)
module mul_sum (
    input wire clk, resetn,
    input wire [31:0] low_low,
    input wire [15:0] low_high, high_low,
    output reg [31:0] result
);
    always @(posedge clk) begin
        if (!resetn) result <= 0;
        else begin
            result[15:0] <= low_low[15:0];
            result[31:16] <= low_low[31:16] + low_high + high_low;
        end
    end
endmodule
