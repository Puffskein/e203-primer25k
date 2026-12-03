/* Experiment 4: polled buttons, nonblocking debounce, MMIO display updates.
 * GPIO numbers below are logical indices, NOT physical FPGA pin numbers.
 */
#include <stdint.h>
#include <platform.h>
#include "button_counter.h"

/* Match these to actual wiring and the CPU/peripheral clock. */
#define BUTTON_INC_GPIO 0u
#define BUTTON_DEC_GPIO 1u
#define APP_CPU_HZ      UINT32_C(18000000)
#define SAMPLE_MS       UINT32_C(1)
#define DEBOUNCE_MS     UINT32_C(20)
#define DISPLAY_HZ      UINT32_C(100) /* complete four-digit frames per second */

#if BUTTON_INC_GPIO >= 32 || BUTTON_DEC_GPIO >= 32 || BUTTON_INC_GPIO == BUTTON_DEC_GPIO
#error "Buttons must use two different GPIO indices in 0..31"
#endif
#if BUTTON_INC_GPIO == 16 || BUTTON_INC_GPIO == 17 || BUTTON_DEC_GPIO == 16 || BUTTON_DEC_GPIO == 17
#error "GPIO16/17 are reserved by this project's UART0 wiring"
#endif

#define INC_MASK (UINT32_C(1) << BUTTON_INC_GPIO)
#define DEC_MASK (UINT32_C(1) << BUTTON_DEC_GPIO)
#define BUTTON_MASK (INC_MASK | DEC_MASK)
#define SAMPLE_CYCLES   ((uint64_t)APP_CPU_HZ * SAMPLE_MS / 1000u)
#define DEBOUNCE_CYCLES ((uint64_t)APP_CPU_HZ * DEBOUNCE_MS / 1000u)
#define LED4_BASE UINT32_C(0x10040000)
#define LED4_REG(offset) (*(volatile uint32_t *)(uintptr_t)(LED4_BASE + (offset)))

static void buttons_init(void)
{
    /* Change only selected pins, preserving UART and other GPIO users. */
    GPIO_REG(GPIO_OUTPUT_EN) &= ~BUTTON_MASK;
    GPIO_REG(GPIO_IOF_EN) &= ~BUTTON_MASK;
    GPIO_REG(GPIO_PULLUP_EN) |= BUTTON_MASK;
    GPIO_REG(GPIO_INPUT_EN) |= BUTTON_MASK;
    GPIO_REG(GPIO_RISE_IE) &= ~BUTTON_MASK;
    GPIO_REG(GPIO_FALL_IE) &= ~BUTTON_MASK;
    GPIO_REG(GPIO_HIGH_IE) &= ~BUTTON_MASK;
    GPIO_REG(GPIO_LOW_IE) &= ~BUTTON_MASK;
}

static void display_number(uint16_t value)
{
    uint8_t digits[4];
    counter_digits(value, digits);
    /* Four independent writes: digit0 is the logical units position. */
    for (unsigned i = 0; i < 4; ++i)
        LED4_REG(4u + 4u * i) = digits[i];
}

int main(void)
{
    button_counter_t counter;
    uint64_t last_sample;
    uint32_t inputs;

    /* Existing start.S calls __libc_init_array, which invokes BSP _init.
     * Do not repeat its UART/time calibration by calling _init here again.
     */
    buttons_init();
    LED4_REG(0) = APP_CPU_HZ / (4u * DISPLAY_HZ);
    inputs = GPIO_REG(GPIO_INPUT_VAL);
    last_sample = get_cycle_value();
    counter_init(&counter, (inputs & INC_MASK) == 0,
                 (inputs & DEC_MASK) == 0, last_sample);
    display_number(counter.value); /* Show 0000 once at startup. */

    for (;;) {
        uint64_t now = get_cycle_value();
        if ((uint64_t)(now - last_sample) >= SAMPLE_CYCLES) {
            last_sample = now; /* Sample now; do not replay missed samples. */
            inputs = GPIO_REG(GPIO_INPUT_VAL);
            if (counter_poll(&counter, (inputs & INC_MASK) == 0,
                             (inputs & DEC_MASK) == 0, now, DEBOUNCE_CYCLES))
                display_number(counter.value);
        }
        /* Other foreground work may run here. No debounce busy-wait.
         * The polling loop still occupies the CPU; it is not sleep.
         */
    }
}
