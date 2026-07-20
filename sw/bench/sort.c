/* Bubble sort: branch-heavy kernel with data-dependent inner-loop branches.
 * 150 elements from a fixed LCG; checksum = sum(a[i] * (i+1)). */
#include "pulsar.h"

#define N 150

static uint32_t lcg(uint32_t *s) {
  *s = *s * 1664525u + 1013904223u;
  return *s;
}

static uint32_t a[N];

int main(void) {
  uint32_t seed = 0x12345678u;
  for (int i = 0; i < N; i++) a[i] = lcg(&seed) & 0xFFFFu;

  counters_t c0 = read_counters();
  for (int i = 0; i < N - 1; i++) {
    for (int j = 0; j < N - 1 - i; j++) {
      if (a[j] > a[j + 1]) {
        uint32_t t = a[j];
        a[j] = a[j + 1];
        a[j + 1] = t;
      }
    }
  }
  counters_t c1 = read_counters();

  uint32_t checksum = 0;
  for (int i = 0; i < N; i++) checksum += a[i] * (uint32_t)(i + 1);
  report_bench("sort", c0, c1, checksum);
  return 0;
}
