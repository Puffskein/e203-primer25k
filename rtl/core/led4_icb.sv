// Four-digit display on the existing peripheral clock (no generated clock).
// O13 selects the 4-KiB window; this slave decodes its byte offsets.
// SEG = {dp,g,f,e,d,c,b,a}; CC is active high for the NMOS display board.
// CC[0] selects the logical units digit; map physical digit order in the CST.
module led4_icb #(
    parameter [31:0] RESET_SCAN_TICKS = 32'd45000 // 18 MHz / 400
) (
    input             clk,
    input             rst_n,
    input             i_icb_cmd_valid,
    output            i_icb_cmd_ready,
    input      [31:0] i_icb_cmd_addr,
    input             i_icb_cmd_read,
    input      [31:0] i_icb_cmd_wdata,
    input      [3:0]  i_icb_cmd_wmask,
    output reg        i_icb_rsp_valid,
    input             i_icb_rsp_ready,
    output reg [31:0] i_icb_rsp_rdata,
    output reg        i_icb_rsp_err,
    output reg [7:0]  led_seg,
    output reg [3:0]  led_cc
);
    reg [31:0] scan_ticks;
    reg [31:0] scan_count;
    reg [1:0] scan_idx;
    reg [3:0] digit0, digit1, digit2, digit3;
    reg [3:0] current_digit;
    reg [31:0] read_data;
    reg address_valid;
    reg [31:0] merged_scan_ticks;
    integer byte_idx;

    // One outstanding transaction. Hold the response until it is accepted.
    // A deliberate idle cycle between transactions keeps the logic simple.
    assign i_icb_cmd_ready = rst_n && !i_icb_rsp_valid;
    wire cmd_fire = i_icb_cmd_valid && i_icb_cmd_ready;
    wire write_fire = cmd_fire && !i_icb_cmd_read && address_valid;
    wire write_scan = write_fire && (i_icb_cmd_addr[11:0] == 12'h000)
                                  && (|i_icb_cmd_wmask);

    // Exact byte-offset decode also rejects unaligned accesses.
    always @* begin
        address_valid = 1'b1;
        read_data = 32'b0;
        case (i_icb_cmd_addr[11:0])
            12'h000: read_data = scan_ticks;
            12'h004: read_data = {28'b0, digit0};
            12'h008: read_data = {28'b0, digit1};
            12'h00c: read_data = {28'b0, digit2};
            12'h010: read_data = {28'b0, digit3};
            default: address_valid = 1'b0;
        endcase
    end

    always @* begin
        merged_scan_ticks = scan_ticks;
        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
            if (i_icb_cmd_wmask[byte_idx])
                merged_scan_ticks[byte_idx*8 +: 8] =
                    i_icb_cmd_wdata[byte_idx*8 +: 8];
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            i_icb_rsp_valid <= 1'b0;
            i_icb_rsp_rdata <= 32'b0;
            i_icb_rsp_err   <= 1'b0;
        end else begin
            if (i_icb_rsp_valid && i_icb_rsp_ready)
                i_icb_rsp_valid <= 1'b0;
            if (cmd_fire) begin
                i_icb_rsp_valid <= 1'b1;
                i_icb_rsp_rdata <= i_icb_cmd_read ? read_data : 32'b0;
                i_icb_rsp_err   <= !address_valid;
            end
        end
    end

    // Software owns the displayed value; hardware only stores and scans it.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scan_ticks <= (RESET_SCAN_TICKS == 0) ? 32'd1 : RESET_SCAN_TICKS;
            digit0 <= 0;
            digit1 <= 0;
            digit2 <= 0;
            digit3 <= 0;
        end else begin
            if (write_scan)
                scan_ticks <= (merged_scan_ticks == 0) ? 32'd1 : merged_scan_ticks;
            if (write_fire && i_icb_cmd_wmask[0]) begin
                case (i_icb_cmd_addr[11:0])
                    12'h004: digit0 <= i_icb_cmd_wdata[3:0];
                    12'h008: digit1 <= i_icb_cmd_wdata[3:0];
                    12'h00c: digit2 <= i_icb_cmd_wdata[3:0];
                    12'h010: digit3 <= i_icb_cmd_wdata[3:0];
                    default: ;
                endcase
            end
        end
    end

    // scan_ticks is a period N, not a terminal count N-1.
    // Restart the interval after reprogramming, including when N decreases.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scan_count <= 0;
            scan_idx <= 0;
        end else if (write_scan) begin
            scan_count <= 0;
            scan_idx <= 0;
        end else if (scan_count >= scan_ticks - 32'd1) begin
            scan_count <= 0;
            scan_idx <= scan_idx + 1'b1;
        end else begin
            scan_count <= scan_count + 1'b1;
        end
    end

    always @* begin
        case (scan_idx)
            2'd0: current_digit = digit0;
            2'd1: current_digit = digit1;
            2'd2: current_digit = digit2;
            2'd3: current_digit = digit3;
            default: current_digit = 4'hf;
        endcase
        case (current_digit)
            4'd0: led_seg = 8'h3f;
            4'd1: led_seg = 8'h06;
            4'd2: led_seg = 8'h5b;
            4'd3: led_seg = 8'h4f;
            4'd4: led_seg = 8'h66;
            4'd5: led_seg = 8'h6d;
            4'd6: led_seg = 8'h7d;
            4'd7: led_seg = 8'h07;
            4'd8: led_seg = 8'h7f;
            4'd9: led_seg = 8'h6f;
            default: led_seg = 8'h00; // 10..15 are stored but displayed blank
        endcase
        led_cc = 4'b0001 << scan_idx;
        if (!rst_n) begin
            led_seg = 8'b0;
            led_cc = 4'b0;
        end
    end
endmodule
