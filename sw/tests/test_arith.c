// C on the chip: variables, constants, stack, and arithmetic against a table from the host compiler.
#include "arith.h"
#include "expected.h"

static int errors;
static volatile int first_error;
static void check(int id, uint32_t got, uint32_t want) { if (got != want) { if (!errors) first_error = id; errors++; } }

static volatile int initialised[4] = { 11, -22, 33, -44 };
static volatile int cleared[8];
static const char text[] = "constants stay in external memory";

int main(void)
{
    // 1. Variables, constants, stack
    check(100, initialised[0] + initialised[1] + initialised[2] + initialised[3], -22);
    for (int i = 0; i < 8; i++) check(101, cleared[i], 0);
    int n = 0;
    while (text[n]) n++;
    check(102, n, sizeof text - 1);

    // 2. Arithmetic: the host compiled the same function
    uint32_t r[ARITH_RESULTS];
    arith(r);
    for (int i = 0; i < ARITH_RESULTS; i++) check(200 + i, r[i], expected[i]);
    return errors ? first_error : 0;
}
