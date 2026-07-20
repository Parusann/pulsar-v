/* Bitwise CRC-32 (reflected, poly 0xEDB88320) over 512 bytes: a tight loop
 * with a hard-to-predict data-dependent branch every bit. */
#include "pulsar.h"

#define LEN 512

static uint32_t lcg(uint32_t *s) {
  *s = *s * 1664525u + 1013904223u;
  return *s;
}

static uint8_t buf[LEN];

int main(void) {
  uint32_t seed = 0xDEADBEEFu;
  for (int i = 0; i < LEN; i++) buf[i] = (uint8_t)(lcg(&seed) >> 24);

  counters_t c0 = read_counters();
  uint32_t crc = 0xFFFFFFFFu;
  for (int i = 0; i < LEN; i++) {
    crc ^= buf[i];
    for (int b = 0; b < 8; b++) {
      if (crc & 1u)
        crc = (crc >> 1) ^ 0xEDB88320u;
      else
        crc >>= 1;
    }
  }
  crc ^= 0xFFFFFFFFu;
  counters_t c1 = read_counters();

  report_bench("crc32", c0, c1, crc);
  return 0;
}
