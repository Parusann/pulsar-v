/* 16x16 integer matrix multiply: load/store dominated with a regular,
 * highly predictable loop structure. Checksum = XOR of all result cells. */
#include "pulsar.h"

#define N 16

static uint32_t lcg(uint32_t *s) {
  *s = *s * 1664525u + 1013904223u;
  return *s;
}

static int32_t ma[N][N], mb[N][N], mc[N][N];

int main(void) {
  uint32_t seed = 0xCAFEBABEu;
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) {
      ma[i][j] = (int32_t)(lcg(&seed) & 0xFFu) - 128;
      mb[i][j] = (int32_t)(lcg(&seed) & 0xFFu) - 128;
    }

  counters_t c0 = read_counters();
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) {
      int32_t acc = 0;
      for (int k = 0; k < N; k++) acc += ma[i][k] * mb[k][j];
      mc[i][j] = acc;
    }
  counters_t c1 = read_counters();

  uint32_t checksum = 0;
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) checksum ^= (uint32_t)mc[i][j];
  report_bench("matmul", c0, c1, checksum);
  return 0;
}
