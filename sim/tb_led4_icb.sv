`timescale 1ns/1ps

// Standalone, self-checking test: no CPU, firmware, FPGA primitive or force.
// Drivers change inputs on falling edges. The monitor samples handshakes on
// rising edges and checks display outputs after the DUT's NBA updates (#1).
module tb_led4_icb;
    localparam [31:0] BASE = 32'h1004_0000;
    localparam integer DEFAULT_TICKS = 45000;
    localparam integer TIMEOUT_CYCLES = 32;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk; // 100 MHz simulation clock; timing checks use cycles.

    reg cmd_valid = 0, cmd_read = 0, rsp_ready = 0;
    reg [31:0] cmd_addr = BASE, cmd_wdata = 0;
    reg [3:0] cmd_wmask = 0;
    wire cmd_ready, rsp_valid, rsp_err;
    wire [31:0] rsp_rdata;
    wire [7:0] seg;
    wire [3:0] cc;

    led4_icb dut (
        .clk(clk), .rst_n(rst_n),
        .i_icb_cmd_valid(cmd_valid), .i_icb_cmd_ready(cmd_ready),
        .i_icb_cmd_addr(cmd_addr), .i_icb_cmd_read(cmd_read),
        .i_icb_cmd_wdata(cmd_wdata), .i_icb_cmd_wmask(cmd_wmask),
        .i_icb_rsp_valid(rsp_valid), .i_icb_rsp_ready(rsp_ready),
        .i_icb_rsp_rdata(rsp_rdata), .i_icb_rsp_err(rsp_err),
        .led_seg(seg), .led_cc(cc)
    );

    // A second instance checks the RESET_SCAN_TICKS=0 parameter boundary.
    reg zero_valid = 0;
    wire zero_ready, zero_rsp_valid, zero_err;
    wire [31:0] zero_rdata;
    wire [7:0] zero_seg;
    wire [3:0] zero_cc;
    led4_icb #(.RESET_SCAN_TICKS(0)) dut_zero (
        .clk(clk), .rst_n(rst_n),
        .i_icb_cmd_valid(zero_valid), .i_icb_cmd_ready(zero_ready),
        .i_icb_cmd_addr(BASE), .i_icb_cmd_read(1'b1),
        .i_icb_cmd_wdata(32'b0), .i_icb_cmd_wmask(4'b0),
        .i_icb_rsp_valid(zero_rsp_valid), .i_icb_rsp_ready(1'b1),
        .i_icb_rsp_rdata(zero_rdata), .i_icb_rsp_err(zero_err),
        .led_seg(zero_seg), .led_cc(zero_cc)
    );

    integer checks = 0, groups = 0;
    integer accepted = 0, responded = 0, cancelled = 0;
    integer ref_digit [0:3];
    reg [31:0] ref_ticks = DEFAULT_TICKS;
    // Countdown model: predicts pin behavior without reading DUT internals.
    reg [31:0] remaining = DEFAULT_TICKS;
    integer ref_idx = 0, zero_idx = 0;
    reg pending = 0, expected_err = 0;
    reg [31:0] expected_data = 0;
    reg stalled = 0, held_err;
    reg [31:0] held_data;
    reg [63:0] display_coverage = 0; // four positions x all 16 nibble values
    reg [15:0] mask_coverage = 0;
    integer i, reg_index, offset;
    reg legal, reconfigure;
    reg [31:0] byte_mask, combined;
    string stage = "startup";

    task automatic check(input bit condition, input string message);
        begin
            checks = checks + 1;
            if (!condition)
                $fatal(1, "FAIL [%s] t=%0t: %s", stage, $time, message);
        end
    endtask

    // Reference truth table, indexed by displayed BCD value.
    function automatic [7:0] segments(input integer value);
        reg [79:0] decimal_lut;
        begin
            decimal_lut = 80'h6f7f077d6d664f5b063f;
            segments = (value < 10) ? decimal_lut[value*8 +: 8] : 8'h00;
        end
    endfunction

    // F02-F13: independent transaction scoreboard and continuous pin checker.
    // Responses are checked BEFORE accepting the next command, preserving order.
    always @(posedge clk) begin
        if (!rst_n) begin
            if (pending) cancelled = cancelled + 1;
            pending = 0;
            stalled = 0;
            ref_ticks = DEFAULT_TICKS;
            remaining = DEFAULT_TICKS;
            ref_idx = 0;
            zero_idx = 0;
            for (i = 0; i < 4; i = i + 1) ref_digit[i] = 0;
            #1;
            check(cmd_ready === 0 && rsp_valid === 0, "reset must disable ICB");
            check(seg === 0 && cc === 0, "reset must blank display");
            check(zero_cc === 0 && zero_seg === 0, "zero-parameter reset blanking");
        end else begin
            check(rsp_valid === 0 || rsp_valid === 1, "unknown rsp_valid");
            check(cmd_ready === 0 || cmd_ready === 1, "unknown cmd_ready");
            if (stalled)
                check(rsp_valid === 1 && rsp_rdata === held_data && rsp_err === held_err,
                      "response changed under backpressure");
            if (rsp_valid) begin
                check(pending, "response without an accepted command");
                check(rsp_rdata === expected_data && rsp_err === expected_err,
                      $sformatf("response expected data=%h err=%b, got data=%h err=%b",
                                expected_data, expected_err, rsp_rdata, rsp_err));
            end
            // Selected implementation allows only one outstanding command.
            if (pending) check(cmd_ready === 0, "ready asserted with pending response");
            stalled = rsp_valid && !rsp_ready;
            if (stalled) begin held_data = rsp_rdata; held_err = rsp_err; end
            if (rsp_valid && rsp_ready) begin
                pending = 0;
                responded = responded + 1;
            end

            reconfigure = 0;
            if (cmd_valid && cmd_ready) begin
                check(!pending, "overwriting an outstanding request");
                accepted = accepted + 1;
                pending = 1;
                offset = cmd_addr & 32'hfff;
                legal = (offset <= 16) && ((offset % 4) == 0);
                expected_err = !legal;
                expected_data = 0;
                if (legal) begin
                    reg_index = offset / 4 - 1;
                    if (cmd_read) begin
                        expected_data = (offset == 0) ? ref_ticks : ref_digit[reg_index];
                    end else begin
                        mask_coverage[cmd_wmask] = 1;
                        if (offset == 0 && cmd_wmask != 0) begin
                            byte_mask = {{8{cmd_wmask[3]}}, {8{cmd_wmask[2]}},
                                         {8{cmd_wmask[1]}}, {8{cmd_wmask[0]}}};
                            combined = (ref_ticks & ~byte_mask) | (cmd_wdata & byte_mask);
                            ref_ticks = combined == 0 ? 1 : combined;
                            reconfigure = 1;
                        end else if (offset != 0 && cmd_wmask[0])
                            ref_digit[reg_index] = cmd_wdata & 15;
                    end
                end
            end
            if (reconfigure) begin remaining = ref_ticks; ref_idx = 0; end
            else if (remaining == 1) begin
                remaining = ref_ticks;
                ref_idx = (ref_idx + 1) % 4;
            end else remaining = remaining - 1;
            zero_idx = (zero_idx + 1) % 4;
            #1;
            check(cc === (4'b0001 << ref_idx),
                  $sformatf("scan position/timing: expected index=%0d got cc=%b", ref_idx, cc));
            check(seg === segments(ref_digit[ref_idx]),
                  $sformatf("segment mismatch: position=%0d digit=%0d seg=%h",
                            ref_idx, ref_digit[ref_idx], seg));
            display_coverage[ref_idx*16 + ref_digit[ref_idx]] = 1;
            check(zero_cc === (4'b0001 << zero_idx) && zero_seg === 8'h3f,
                  "zero reset parameter must scan 0000 with N=1");
        end
    end

    task automatic tick(input integer n);
        repeat (n) begin @(posedge clk); #2; end
    endtask

    task automatic begin_group(input string name);
        begin stage = name; groups = groups + 1; $display("TEST %0d: %s", groups, stage); end
    endtask

    task automatic reset_dut;
        begin
            @(negedge clk);
            rst_n = 0; cmd_valid = 0; rsp_ready = 0; zero_valid = 0;
            #1;
            check(cc === 0 && seg === 0 && rsp_valid === 0 && cmd_ready === 0,
                  "asynchronous reset assertion");
            tick(3);
            @(negedge clk); rst_n = 1;
        end
    endtask

    task automatic await_command;
        integer n;
        begin : wait_cmd
            for (n = 0; n < TIMEOUT_CYCLES; n = n + 1) begin
                @(posedge clk);
                if (cmd_ready === 1) begin #2; disable wait_cmd; end
                #2;
            end
            $fatal(1, "FAIL [%s]: command timeout", stage);
        end
    endtask

    task automatic await_response;
        integer n;
        begin : wait_rsp
            for (n = 0; n < TIMEOUT_CYCLES; n = n + 1) begin
                @(posedge clk);
                if (rsp_valid === 1 && rsp_ready === 1) begin #2; disable wait_rsp; end
                #2;
            end
            $fatal(1, "FAIL [%s]: response timeout", stage);
        end
    endtask

    task automatic request(input bit rd, input [11:0] off,
                           input [31:0] data, input [3:0] mask);
        begin
            @(negedge clk);
            cmd_valid = 1; cmd_read = rd; cmd_addr = BASE + off;
            cmd_wdata = data; cmd_wmask = mask; rsp_ready = 0;
            await_command();
            @(negedge clk); cmd_valid = 0;
        end
    endtask

    task automatic transact(input bit rd, input [11:0] off,
                            input [31:0] data, input [3:0] mask,
                            input integer stall_cycles);
        begin
            request(rd, off, data, mask);
            tick(stall_cycles);
            @(negedge clk); rsp_ready = 1;
            await_response();
            @(negedge clk); rsp_ready = 0;
        end
    endtask

    task automatic wr(input [11:0] off, input [31:0] value, input [3:0] mask);
        transact(0, off, value, mask, 0);
    endtask
    task automatic rd(input [11:0] off);
        transact(1, off, 0, 0, 0);
    endtask
    task automatic read_all;
        integer k;
        for (k = 0; k < 5; k = k + 1) rd(k*4);
    endtask
    task automatic number(input [15:0] bcd);
        integer k;
        for (k = 0; k < 4; k = k + 1) wr(4+k*4, (bcd >> (k*4)) & 15, 4'hf);
    endtask

    integer m, d, k, before_count;
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_led4_icb.vcd");
            $dumpvars(0, tb_led4_icb);
        end
        begin_group("F08/F09 reset defaults and full default scan frame");
        reset_dut();
        read_all();
        tick(4*DEFAULT_TICKS + 8);
        @(negedge clk); zero_valid = 1;
        @(posedge clk); check(zero_ready === 1, "zero-parameter read accepted"); #2;
        check(zero_rsp_valid === 1 && zero_rdata === 1 && zero_err === 0,
              "zero parameter must read back N=1");
        @(negedge clk); zero_valid = 0;

        begin_group("F06/F11/F13 display 1234 then 6789; local digit update");
        wr(0, 8, 15);
        number(16'h1234); read_all(); tick(40);
        number(16'h6789); read_all(); tick(40);
        wr(8, 32'hffff_fff2, 1); read_all(); tick(40);

        begin_group("F07 all 16 byte masks, preservation and zero-mask side effects");
        for (m = 0; m < 16; m = m + 1) begin
            wr(0, 32'h1234_5678, 15);
            wr(0, 32'h89ab_cdef, m[3:0]); rd(0);
            for (k = 0; k < 4; k = k + 1) begin
                wr(4+k*4, 5, 15);
                wr(4+k*4, 32'hffff_fff9, m[3:0]);
                rd(4+k*4);
            end
        end
        wr(0, 8, 15); tick(13);
        wr(0, 32'hffff_ffff, 0); // Continuous pin checker must see no restart.
        transact(1, 0, 32'hdead_beef, 15, 0); // Read ignores data/mask.
        tick(40);

        begin_group("F06 invalid offsets, unaligned access and window-end offsets");
        for (k = 1; k < 20; k = k + 1)
            if ((k % 4) != 0) begin wr(k, 32'hffffffff, 15); rd(k); end
        wr(12'h014, 9, 15); rd(12'h014);
        wr(12'h104, 9, 15); rd(12'h104);
        wr(12'hffc, 9, 15); rd(12'hffc);
        wr(12'hfff, 9, 15); rd(12'hfff);
        read_all();

        begin_group("F02-F04 backpressure, held valid and ordered transactions");
        transact(1, 4, 0, 0, 12);
        transact(0, 4, 7, 15, 12);
        transact(1, 12'h104, 0, 0, 12); // Also hold an error response.
        request(1, 4, 0, 0); // Leave a response pending.
        @(negedge clk);
        cmd_valid = 1; cmd_read = 0; cmd_addr = BASE+8; cmd_wdata = 3; cmd_wmask = 15;
        before_count = accepted;
        tick(12);
        check(accepted == before_count, "blocked request must not be accepted");
        @(negedge clk); rsp_ready = 1;
        await_response(); // Old response retires; waiting request remains valid.
        await_command();
        // Keep valid high across successive DIFFERENT transactions.
        @(negedge clk); cmd_addr = BASE+12; cmd_wdata = 4;
        await_command();
        @(negedge clk); cmd_addr = BASE+16; cmd_wdata = 5;
        await_command();
        @(negedge clk); cmd_valid = 0;
        await_response();
        @(negedge clk); rsp_ready = 0;
        check(accepted == before_count+3, "held-valid stream must accept three commands");
        read_all();

        begin_group("F10 N=0/1/2, shortening, lengthening and partial reconfiguration");
        wr(0, 0, 15); rd(0); tick(20);
        wr(0, 1, 15); tick(20);
        wr(0, 2, 15); tick(24);
        wr(0, 100, 15); tick(53);
        wr(0, 2, 15); tick(24);
        wr(0, 19, 15); tick(80);
        wr(0, 3, 1); rd(0); tick(32);
        wr(0, 32'hffffffff, 15); rd(0); tick(32);
        wr(0, 2, 15); tick(24); // Large N is read/hold/reconfigure tested, not full wrap.

        begin_group("F11 all 16 values at all four positions, including blank codes");
        wr(0, 4, 15);
        for (d = 0; d < 16; d = d + 1) begin
            number(d * 16'h1111);
            read_all(); tick(24);
        end
        number(16'h1234); tick(200); read_all(); // No automatic count overwrite.

        begin_group("F08 reset cancels blocked response and pending unaccepted write");
        request(0, 4, 9, 15);
        tick(4);
        @(negedge clk);
        cmd_valid = 1; cmd_read = 0; cmd_addr = BASE+8; cmd_wdata = 8; cmd_wmask = 15;
        tick(4);
        reset_dut(); read_all();
        // valid during reset must not write anything.
        @(negedge clk); rst_n = 0; cmd_valid = 1; cmd_addr = BASE+4;
        cmd_read = 0; cmd_wdata = 7; cmd_wmask = 15;
        tick(3);
        @(negedge clk); cmd_valid = 0; rst_n = 1;
        read_all();
        wr(0, 4, 15); number(16'h6789); tick(40); read_all();
        tick(8);

        check(!pending && rsp_valid === 0, "all responses drained");
        check(accepted == responded + cancelled, "request/response/reset accounting");
        check(cancelled == 1, "exactly one accepted transaction cancelled by reset");
        check(mask_coverage === 16'hffff, "all write masks exercised");
        check(display_coverage === 64'hffffffffffffffff, "all digit/position combinations observed");
        $display("PASS: tb_led4_icb groups=%0d checks=%0d accepted=%0d responded=%0d cancelled=%0d",
                 groups, checks, accepted, responded, cancelled);
        $display("COVERAGE: masks=%h display=%h", mask_coverage, display_coverage);
        $finish;
    end

    initial begin
        #20000000;
        $fatal(1, "FAIL [%s]: global watchdog timeout", stage);
    end
endmodule
