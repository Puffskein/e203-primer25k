// Tang Primer 25K + course LED_SEG_DISPLAY expansion board.
// Physical CC1 is leftmost; the peripheral's digit0 is the units digit.
module e203_primer25k_top (
    input        clk50,
    input        reset_btn,    // Dock S1/H11: HIGH when pressed
    input        key_inc_n,    // Expansion KEY1/E11: LOW when pressed
    input        key_dec_n,    // Expansion KEY2/E10: LOW when pressed
    input        uart_rx,
    output       uart_tx,
    output [7:0] led_seg,      // {dp,g,f,e,d,c,b,a}, active HIGH
    output [3:0] led_cc        // [0]=CC4 units ... [3]=CC1 thousands
);
    wire [31:0] gpio_in = {15'h7fff, uart_rx, 14'h3fff, key_dec_n, key_inc_n};
    wire [31:0] gpio_out;
    assign uart_tx = gpio_out[17];

    // The existing GPIO peripheral synchronizes external inputs. Firmware
    // performs debounce; do not create a separate clock for the buttons.
    e203_soc_demo u_soc (
        .clk_in(clk50), .erstn(~reset_btn),
        .led_seg(led_seg), .led_cc(led_cc),
        .gpio_in(gpio_in), .gpio_out(gpio_out),
        .tck(1'b0), .tms(1'b1), .tdi(1'b1), .tdo(),
        .qspi_in(4'hf), .qspi_out(), .qspi_sck(), .qspi_cs(),
        .dbgmode0_n(1'b1), .dbgmode1_n(1'b1), .dbgmode3_n(1'b1),
        .bootrom_n(1'b0), .aon_pmu_dwakeup_n(1'b1),
        .aon_pmu_padrst(), .aon_pmu_vddpaden()
    );
endmodule
