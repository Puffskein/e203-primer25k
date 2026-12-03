`timescale 1ns/1ps
`define USING_IVERILOG
`define PERIPS uut.e203_soc_ins.u_e203_subsys_top.u_e203_subsys_main.u_e203_subsys_perips
`define GPIO_IP `PERIPS.u_sirv_gpio_top.u_sirv_gpio

// Real E203 executes ram.hex; stimulus touches GPIO pins only.
// Hierarchical nets below are READ-ONLY probes, never force/deposit targets.
module sys_tb_top;
    localparam integer CPU_HZ = 18000000;
    localparam integer CYCLES_MS = CPU_HZ / 1000;
    localparam integer SCAN_TICKS = CPU_HZ / 400;
    localparam time MS = 1000000; // ns
    reg clk = 0;
    reg rst_n = 0;
    always #18.518519 clk = ~clk; // 27 MHz board input, 1 ps precision
    reg [31:0] gpio_in = 32'h00010003; // UART RX high; buttons released
    wire [31:0] gpio_out;
    wire [7:0] led_seg;
    wire [3:0] led_cc;

    e203_soc_demo uut (
        .clk_in(clk), .erstn(rst_n),
        .led_seg(led_seg), .led_cc(led_cc),
        .gpio_in(gpio_in), .gpio_out(gpio_out),
        .tck(1'b0), .tms(1'b1), .tdi(1'b1), .tdo(),
        .qspi_in(4'hf), .qspi_out(), .qspi_sck(), .qspi_cs(),
        .dbgmode0_n(1'b1), .dbgmode1_n(1'b1), .dbgmode3_n(1'b1),
        .bootrom_n(1'b0), .aon_pmu_dwakeup_n(1'b1),
        .aon_pmu_padrst(), .aon_pmu_vddpaden()
    );

    wire core_clk = `PERIPS.clk;
    wire per_reset_n = `PERIPS.rst_n;
    wire cmd_valid = `PERIPS.expl_axi_icb_cmd_valid;
    wire cmd_ready = `PERIPS.expl_axi_icb_cmd_ready;
    wire [31:0] cmd_addr = `PERIPS.expl_axi_icb_cmd_addr;
    wire cmd_read = `PERIPS.expl_axi_icb_cmd_read;
    wire [31:0] cmd_data = `PERIPS.expl_axi_icb_cmd_wdata;
    wire [3:0] cmd_mask = `PERIPS.expl_axi_icb_cmd_wmask;
    wire rsp_valid = `PERIPS.expl_axi_icb_rsp_valid;
    wire rsp_ready = `PERIPS.expl_axi_icb_rsp_ready;
    wire rsp_err = `PERIPS.expl_axi_icb_rsp_err;
    wire [31:0] rsp_data = `PERIPS.expl_axi_icb_rsp_rdata;
    wire [31:0] gpio_oe = `GPIO_IP.oeReg_io_q;
    wire [31:0] gpio_ie = `GPIO_IP.ieReg_io_q;
    wire [31:0] gpio_iof = `GPIO_IP.iofEnReg_io_q;

    integer cycles = 0, checks = 0, groups = 0;
    integer requests = 0, responses = 0, updates = 0;
    integer digits [0:3];
    integer write_position = 0;
    integer expected_value = 0, actual_value = -1;
    integer earliest_cycle = 0;
    bit allow_update = 1, scan_configured = 0, initialized = 0, pending = 0;
    bit scan_write;
    integer index, dwell = 0;
    reg [3:0] last_cc = 0, visible_mask = 0;
    bit stalled = 0;
    reg [31:0] held_data;
    reg held_err;
    string stage = "boot and firmware initialization";

    task automatic check(input bit ok, input string message);
        begin
            checks = checks + 1;
            if (!ok) $fatal(1, "FAIL [%s] t=%0t: %s", stage, $time, message);
        end
    endtask

    function automatic [7:0] segment_code(input integer value);
        reg [79:0] lut;
        begin
            lut = 80'h6f7f077d6d664f5b063f;
            segment_code = (value >= 0 && value <= 9) ? lut[value*8 +: 8] : 0;
        end
    endfunction

    // Observe CPU MMIO at O13. Check exact software writes and bus responses.
    always @(posedge core_clk) begin
        cycles = cycles + 1;
        if (per_reset_n === 1'b1) begin
            if (stalled)
                check(rsp_valid === 1 && rsp_data === held_data && rsp_err === held_err,
                      "O13 response changed while stalled");
            if (rsp_valid === 1) begin
                check(pending, "unexpected O13 response");
                check(rsp_err === 0, "O13 access returned error");
            end
            stalled = rsp_valid === 1 && rsp_ready !== 1;
            if (stalled) begin held_data = rsp_data; held_err = rsp_err; end
            if (rsp_valid === 1 && rsp_ready === 1) begin
                responses = responses + 1;
                pending = 0;
            end
            scan_write = 0;
            if (cmd_valid === 1 && cmd_ready === 1) begin
                check(!pending, "more than one outstanding O13 transaction");
                pending = 1;
                requests = requests + 1;
                check(cmd_read === 0 && cmd_mask === 4'hf,
                      "firmware must issue full-word display writes");
                if (cmd_addr === 32'h10040000) begin
                    check(!scan_configured && updates == 0, "scan period rewritten unexpectedly");
                    check(cmd_data === SCAN_TICKS, "wrong scan period or firmware clock setting");
                    scan_configured = 1;
                    scan_write = 1;
                end else begin
                    check(scan_configured, "digits written before scan setup");
                    check(allow_update, "extra display write: idle, bounce, long hold or both keys");
                    check(cycles >= earliest_cycle, "count updated before debounce interval elapsed");
                    check(cmd_addr === (32'h10040004 + 4*write_position),
                          "wrong display address or digit write order");
                    check(cmd_data <= 9, "non-decimal display data");
                    digits[write_position] = cmd_data;
                    write_position = write_position + 1;
                    if (write_position == 4) begin
                        actual_value = digits[0]+10*digits[1]+100*digits[2]+1000*digits[3];
                        check(actual_value == expected_value,
                              $sformatf("expected count %04d, got %04d", expected_value, actual_value));
                        updates = updates + 1;
                        initialized = 1;
                        allow_update = 0;
                        write_position = 0;
                        $display("UPDATE %0d: count=%04d at %0t", updates, actual_value, $time);
                    end
                end
            end
            // Sample after sequential and combinational propagation. Permit
            // mixed old/new digits during the firmware's four separate writes.
            #1;
            if (scan_configured) begin
                check((gpio_oe & 3) === 0 && (gpio_ie & 3) === 3 && (gpio_iof & 3) === 0,
                      "GPIO0/1 must remain enabled GPIO inputs");
                case (led_cc)
                    4'b0001: index = 0;
                    4'b0010: index = 1;
                    4'b0100: index = 2;
                    4'b1000: index = 3;
                    default: begin index = 0; $fatal(1, "FAIL [%s]: unknown/non-onehot top-level CC", stage); end
                endcase
                check(led_seg === segment_code(digits[index]),
                      "top-level segment data does not match CPU-written digit");
                if (scan_write) begin
                    check(led_cc === 4'b0001, "scan configuration must restart at units");
                    last_cc = led_cc;
                    dwell = 0;
                end else begin
                    dwell = dwell + 1;
                    if (led_cc !== last_cc) begin
                        check(dwell == SCAN_TICKS, "wrong top-level scan interval");
                        check(led_cc === {last_cc[2:0],last_cc[3]}, "wrong scan order");
                        last_cc = led_cc;
                        dwell = 0;
                    end else check(dwell < SCAN_TICKS, "scan stopped or switched late");
                end
                if (initialized && !allow_update && write_position == 0 && actual_value == expected_value)
                    visible_mask = visible_mask | led_cc;
            end
        end
    end

    task automatic wait_ms(input integer milliseconds);
        repeat (milliseconds*CYCLES_MS) begin @(posedge core_clk); #2; end
    endtask

    task automatic buttons(input bit inc, input bit dec);
        begin
            @(negedge core_clk);
            gpio_in[0] = !inc;
            gpio_in[1] = !dec;
        end
    endtask

    task automatic group(input string title);
        begin stage = title; groups = groups+1; $display("TEST %0d: %s",groups,stage); end
    endtask

    task automatic see_all_digits;
        integer n;
        begin : visibility
            @(negedge core_clk); visible_mask = 0;
            for (n = 0; n < 5*SCAN_TICKS; n = n + 1) begin
                @(posedge core_clk); #2;
                if (visible_mask === 4'hf) disable visibility;
            end
            $fatal(1, "FAIL [%s]: not all four top-level digits observed",stage);
        end
    endtask

    task automatic await_update(input integer previous_updates, input integer max_ms);
        integer n;
        begin : update_wait
            for (n = 0; n < max_ms*CYCLES_MS; n = n + 1) begin
                @(posedge core_clk); #2;
                if (updates == previous_updates+1) disable update_wait;
            end
            $fatal(1,"FAIL [%s]: firmware update timeout; check fresh ram.hex, clock and GPIO",stage);
        end
    endtask

    task automatic press_to(input bit inc, input bit dec, input integer target);
        integer old_updates;
        begin
            @(negedge core_clk);
            expected_value = target;
            allow_update = 1;
            earliest_cycle = cycles + 20*CYCLES_MS;
            old_updates = updates;
            gpio_in[0] = !inc;
            gpio_in[1] = !dec;
            await_update(old_updates, 60);
            see_all_digits();
        end
    endtask

    task automatic release_keys;
        begin buttons(0,0); wait_ms(30); end
    endtask

    integer fd;
    initial begin
        digits[0]=0; digits[1]=0; digits[2]=0; digits[3]=0;
        fd = $fopen("../firmware/hello_world/Debug/ram.hex", "r");
        if (!fd) $fatal(1,"Missing ram.hex: build firmware, then run vvp from sim directory");
        $fclose(fd);
        if ($test$plusargs("vcd")) begin
            $dumpfile("soc_buttons.vcd");
            $dumpvars(1, sys_tb_top); // Only probes, not the entire CPU/memory hierarchy.
        end
        repeat (8640) @(posedge clk);
        @(negedge clk); rst_n = 1;

        group("boot: GPIO inputs, scan setup and visible 0000");
        await_update(0, 200);
        see_all_digits();
        wait_ms(30);

        group("short bounce must not count");
        buttons(1,0); wait_ms(3);
        buttons(0,0); wait_ms(2);
        buttons(1,0); wait_ms(2);
        release_keys();

        group("increment to 0001 and long hold without repeats");
        press_to(1,0,1); wait_ms(50); release_keys();
        group("release and press again: 0002");
        press_to(1,0,2); release_keys();
        group("decrement: 0002 -> 0001 -> 0000");
        press_to(0,1,1); release_keys();
        press_to(0,1,0); release_keys();
        group("wrap: 0000 -> 9999 -> 0000");
        press_to(0,1,9999); release_keys();
        press_to(1,0,0); release_keys();
        group("both pressed and one still held: no count");
        buttons(1,1); wait_ms(35);
        buttons(0,1); wait_ms(35);
        release_keys();
        group("resume after both released: 0001");
        press_to(1,0,1); release_keys();
        see_all_digits();
        check(updates == 8, "expected initial display plus seven count changes");
        check(requests == 33 && responses == 33 && !pending,
              "expected one scan write plus 8*4 acknowledged digit writes");
        check(write_position == 0 && !allow_update, "partial/missing final update");
        $display("PASS: soc_buttons groups=%0d updates=%0d requests=%0d responses=%0d checks=%0d",
                 groups,updates,requests,responses,checks);
        $finish;
    end

    // Wall-clock simulation deadline also catches clocks that never start.
    initial begin
        #(2000*MS);
        $fatal(1,"FAIL [%s]: global 2-second simulation watchdog",stage);
    end
endmodule
`undef GPIO_IP
`undef PERIPS
