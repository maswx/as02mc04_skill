`timescale 1ns/1ps
module tb_fft_stream;
    bit clk, resetn;
    always #2 clk = ~clk;
    bit [255:0] h2c_data;
    bit [31:0] h2c_keep;
    bit h2c_last, h2c_valid, c2h_ready;
    wire h2c_ready, c2h_valid, c2h_last, error, busy;
    wire [255:0] c2h_data;
    wire [31:0] c2h_keep;
    fft_stream dut (.*);

    reg [31:0] samples [0:1023];
    task automatic send(input integer length, input integer bad_keep);
        for (int i = 0; i < length; i++) begin
            repeat ($urandom_range(0, 3)) @(negedge clk);
            for (int j = 0; j < 8; j++)
                h2c_data[j*32 +: 32] = samples[(8*i+j)%1024];
            h2c_keep = i == bad_keep ? 32'h0fffffff : 32'hffffffff;
            h2c_last = i == length-1;
            h2c_valid = 1;
            do @(posedge clk); while (!h2c_ready);
            @(negedge clk);
            h2c_valid = 0;
        end
    endtask

    task automatic receive(input string filename);
        integer fd;
        if (filename != "") begin
            fd = $fopen(filename, "wb");
            if (!fd) $fatal(1, "Cannot open capture");
        end
        // The host posts no read until the entire write has completed.
        wait (c2h_valid);
        repeat (80) @(negedge clk);
        for (int i = 0; i < 256; i++) begin
            if (i == 255) begin
                @(negedge clk);
                c2h_ready = 0;
                wait (c2h_valid && c2h_last);
                repeat (15) @(negedge clk);
            end
            do begin
                @(negedge clk);
                c2h_ready = $urandom_range(0, 3) == 0;
                @(posedge clk);
                if (c2h_ready && c2h_valid) begin
                    if (c2h_last !== (i == 255) || c2h_keep !== 32'hffffffff ||
                        $isunknown(c2h_data)) $fatal(1, "Bad C2H beat %0d", i);
                    if (filename == "") begin
                        if (c2h_data !== {4{64'hfffff800_00001000}})
                            $fatal(1, "Complex impulse mismatch at %0d: %h", i, c2h_data);
                    end else begin
                        for (int j = 0; j < 32; j++)
                            $fwrite(fd, "%c", c2h_data[8*j +: 8]);
                    end
                end
            end while (!(c2h_valid && c2h_ready));
        end
        @(negedge clk);
        c2h_ready = 0;
        if (filename != "") $fclose(fd);
        if (busy || !h2c_ready) $fatal(1, "Failed to release frame");
    endtask

    bit stalled;
    reg [256:0] held;
    always @(posedge clk) begin
        if (stalled && (!c2h_valid || {c2h_last,c2h_data} !== held))
            $fatal(1, "C2H changed while stalled");
        stalled <= c2h_valid && !c2h_ready;
        held <= {c2h_last,c2h_data};
    end

    initial begin
        #120000;
        $fatal(1, "FFT timeout");
    end
    initial begin
        repeat (40) @(negedge clk);
        resetn = 1;
        $readmemh("input.hex", samples);
        send(5, -1);
        if (!error || busy) $fatal(1, "Early TLAST not rejected");
        resetn = 0;
        repeat (8) @(negedge clk);
        resetn = 1;
        if (error || busy || c2h_valid) $fatal(1, "Reset failed");
        send(128, -1);
        receive("capture.bin");
        $readmemh("fractional.hex", samples);
        send(128, -1);
        receive("fractional.bin");
        if (error) $fatal(1, "Unexpected framing error");
        send(128, 50);
        if (!error || busy) $fatal(1, "Short TKEEP not rejected");
        send(129, -1);
        if (busy || c2h_valid) $fatal(1, "Failed to discard malformed input");
        for (int i = 0; i < 1024; i++) samples[i] = i == 0 ? 32'hf8001000 : 0;
        send(128, -1);
        receive("");
        if (!error) $fatal(1, "Error flag not sticky");
        $display("PASS: FFT AXIS framing, stalls, sine captures and complex impulse");
        $finish;
    end
endmodule
