/* Dhrystone-flavored mixed workload: record copies, string handling,
 * pointer chasing and calls through a function pointer, 100 iterations. */
#include "pulsar.h"

typedef struct rec {
  struct rec *next;
  uint32_t kind;
  uint32_t value;
  char name[12];
} rec_t;

static rec_t pool[8];
static char sbuf[16];

static uint32_t str_len(const char *s) {
  uint32_t n = 0;
  while (s[n]) n++;
  return n;
}

static void str_cpy(char *d, const char *s) {
  while ((*d++ = *s++)) {
  }
}

static int str_cmp(const char *x, const char *y) {
  while (*x && *x == *y) {
    x++;
    y++;
  }
  return (int)(uint8_t)*x - (int)(uint8_t)*y;
}

static uint32_t mix7(uint32_t v) { return v * 7u + 3u; }
static uint32_t mix13(uint32_t v) { return v * 13u + 1u; }

int main(void) {
  static const char *names[4] = {"alpha", "bravo", "charlie", "delta"};
  uint32_t acc = 0;

  counters_t c0 = read_counters();
  for (uint32_t it = 0; it < 100; it++) {
    uint32_t (*fn)(uint32_t) = (it & 1u) ? mix7 : mix13;
    for (int i = 0; i < 8; i++) {
      pool[i].next = &pool[(i + 3) & 7];
      pool[i].kind = it & 3u;
      pool[i].value = fn(it + (uint32_t)i);
      str_cpy(pool[i].name, names[i & 3]);
    }
    rec_t *p = &pool[0];
    for (int hop = 0; hop < 8; hop++) {
      acc += p->value;
      if (p->kind == 2u && str_cmp(p->name, "charlie") == 0) acc ^= 0x5A5Au;
      p = p->next;
    }
    str_cpy(sbuf, names[it & 3]);
    acc += str_len(sbuf);
  }
  counters_t c1 = read_counters();

  report_bench("dhry", c0, c1, acc);
  return 0;
}
