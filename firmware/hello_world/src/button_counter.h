#ifndef BUTTON_COUNTER_H
#define BUTTON_COUNTER_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    bool candidate;       /* Most recently observed raw pressed/released state. */
    bool stable;          /* State accepted after a full debounce interval. */
    uint64_t changed_at;
} debounced_button_t;

typedef struct {
    debounced_button_t inc;
    debounced_button_t dec;
    uint16_t value;
    bool suppress;        /* Both keys pressed: wait for full stable release. */
} button_counter_t;

static inline void button_init(debounced_button_t *b, bool pressed, uint64_t now)
{
    b->candidate = pressed;
    b->stable = pressed;
    b->changed_at = now;
}

/* Return one event only on a debounced RELEASED -> PRESSED transition. */
static inline bool button_poll(debounced_button_t *b, bool pressed,
                               uint64_t now, uint64_t debounce_cycles)
{
    if (pressed != b->candidate) {
        b->candidate = pressed;
        b->changed_at = now;
    }
    if (b->candidate != b->stable &&
        (uint64_t)(now - b->changed_at) >= debounce_cycles) {
        b->stable = b->candidate;
        return b->stable;
    }
    return false;
}

static inline void counter_init(button_counter_t *c, bool inc, bool dec, uint64_t now)
{
    button_init(&c->inc, inc, now);
    button_init(&c->dec, dec, now);
    c->value = 0;
    /* Ignore keys held during boot until both have been released stably. */
    c->suppress = inc || dec;
}

/* Return true exactly when the count changes, avoiding redundant MMIO writes. */
static inline bool counter_poll(button_counter_t *c, bool inc, bool dec,
                                uint64_t now, uint64_t debounce_cycles)
{
    bool inc_event = button_poll(&c->inc, inc, now, debounce_cycles);
    bool dec_event = button_poll(&c->dec, dec, now, debounce_cycles);
    if (inc && dec)
        c->suppress = true;
    if (c->suppress) {
        if (!inc && !dec && !c->inc.stable && !c->dec.stable)
            c->suppress = false;
        return false;
    }
    if (inc_event && !dec && !c->dec.stable) {
        c->value = c->value == 9999 ? 0 : c->value + 1;
        return true;
    }
    if (dec_event && !inc && !c->inc.stable) {
        c->value = c->value == 0 ? 9999 : c->value - 1;
        return true;
    }
    return false;
}

static inline void counter_digits(uint16_t value, uint8_t digits[4])
{
    for (unsigned i = 0; i < 4; ++i) {
        digits[i] = value % 10u;
        value /= 10u;
    }
}

#endif
