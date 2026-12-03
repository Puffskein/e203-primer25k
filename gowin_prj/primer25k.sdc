create_clock -name clk50 -period 20.000 [get_ports {clk50}]
create_generated_clock -name sys18 -source [get_ports {clk50}] -multiply_by 9 -divide_by 25 [get_pins {u_soc/clk_unit/pll/CLKOUT0}]
create_generated_clock -name rtc35k -source [get_pins {u_soc/clk_unit/pll/CLKOUT0}] -divide_by 512 [get_regs {u_soc/clk_unit/rtc_div[8]}]

# Buttons/reset and UART RX are asynchronous external inputs. Internal
# synchronization stages and ALL system/RTC paths remain timed.
set_false_path -from [get_ports {key_inc_n key_dec_n reset_btn uart_rx}]
# LED outputs and asynchronous UART TX do not connect to a clocked receiver.
set_false_path -to [get_ports {led_seg[*] led_cc[*] uart_tx}]
