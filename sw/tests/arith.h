// Multiplication, division, 64-bit and other arithmetic. The host and the chip both compile this.
#include <stdint.h>
#define ARITH_RESULTS 24
static uint32_t mix(uint32_t h, uint32_t v) { h ^= v; h *= 16777619u; return h ^ (h >> 13); }
static __attribute__((noinline)) void arith(uint32_t *out)
{
    static const uint32_t v[] = { 3, 1000003, 0x7fffffff, 0x80000000u, 0xdeadbeefu, 0xffffffffu };
    const int n = sizeof v / sizeof v[0];
    for (int i = 0; i < ARITH_RESULTS; i++) out[i] = 2166136261u;
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) {
        volatile uint32_t a = v[i], b = v[j];
        int32_t sa = a, sb = b;
        out[0] = mix(out[0], a * b);
        out[1] = mix(out[1], (uint32_t)(((uint64_t)a * b) >> 32));
        out[2] = mix(out[2], (uint32_t)(((int64_t)sa * sb) >> 32));
        out[3] = mix(out[3], (uint32_t)(((int64_t)sa * (int64_t)(uint64_t)b) >> 32));
        if (b) { out[4] = mix(out[4], a / b); out[5] = mix(out[5], a % b); }
        if (b && !(a == 0x80000000u && b == 0xffffffffu)) { out[6] = mix(out[6], sa / sb); out[7] = mix(out[7], sa % sb); }
        out[8] = mix(out[8], a << (b & 31)); out[9] = mix(out[9], a >> (b & 31)); out[10] = mix(out[10], sa >> (b & 31));
        out[11] = mix(out[11], (a < b) | ((sa < sb) << 1) | ((a == b) << 2));
    }
    for (int i = 0; i < n; i++) {                   // 64-bit division: library routine of 1.4 KB and 650 cycles, % needs as much again
        uint64_t q = (uint64_t)v[i] << 32 | v[n - 1 - i], d = q / 1000003u;
        out[12] = mix(out[12], (uint32_t)d); out[13] = mix(out[13], (uint32_t)(q - d * 1000003u));
    }
    uint8_t bytes[16]; int16_t half[8];             // byte and halfword accesses
    for (int i = 0; i < 16; i++) bytes[i] = (uint8_t)(i * 37 + 200);
    for (int i = 0; i < 8; i++) half[i] = (int16_t)(bytes[2 * i] << 8 | bytes[2 * i + 1]);
    for (int i = 0; i < 8; i++) { out[14] = mix(out[14], half[i]); out[15] = mix(out[15], (int8_t)bytes[i] * half[7 - i]); }
    uint32_t s = 42, a[24];                         // sorting, recursion-free
    for (int i = 0; i < 24; i++) a[i] = s = s * 1664525u + 1013904223u;
    for (int i = 1; i < 24; i++) { uint32_t t = a[i]; int j = i; while (j > 0 && a[j - 1] > t) { a[j] = a[j - 1]; j--; } a[j] = t; }
    for (int i = 0; i < 24; i++) out[16] = mix(out[16], a[i]);
    uint32_t crc = ~0u;
    for (int i = 0; i < 16; i++) { crc ^= bytes[i]; for (int k = 0; k < 8; k++) crc = crc >> 1 ^ (0xedb88320u & -(crc & 1)); }
    out[17] = ~crc;
}
#ifdef HOST
#include <stdio.h>
int main(void)
{
    uint32_t r[ARITH_RESULTS];
    arith(r);
    printf("static const uint32_t expected[] = {");
    for (int i = 0; i < ARITH_RESULTS; i++) printf(" 0x%08xu,", r[i]);
    printf(" };\n");
}
#endif
