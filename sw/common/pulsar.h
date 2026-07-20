/* Minimal bare-metal support for Pulsar-V test programs: MMIO console,
 * counter access, and formatted printing. */
#ifndef PULSAR_H
#define PULSAR_H

#include <stdint.h>

#define MMIO_PUTCHAR (*(volatile uint32_t *)0x10000000u)
#define MMIO_EXIT    (*(volatile uint32_t *)0x10000008u)

#define CSR_READ(addr)                                        \
  ({                                                          \
    uint32_t v_;                                              \
    __asm__ volatile("csrr %0, " #addr : "=r"(v_));           \
    v_;                                                       \
  })

#define rd_cycle()    CSR_READ(0xc00)
#define rd_instret()  CSR_READ(0xc02)
#define rd_ldstall()  CSR_READ(0x7c0)
#define rd_flush()    CSR_READ(0x7c1)
#define rd_cf()       CSR_READ(0x7c2)
#define rd_cftaken()  CSR_READ(0x7c3)
#define rd_br()       CSR_READ(0x7c4)
#define rd_brtaken()  CSR_READ(0x7c5)
#define rd_btbhit()   CSR_READ(0x7c6)
#define rd_btbright() CSR_READ(0x7c7)

static inline void put_char(char c) { MMIO_PUTCHAR = (uint32_t)c; }

static inline void print_str(const char *s) {
  while (*s) put_char(*s++);
}

static inline void print_uint(uint32_t v) {
  char buf[10];
  int i = 0;
  if (v == 0) {
    put_char('0');
    return;
  }
  while (v) {
    buf[i++] = (char)('0' + v % 10u);
    v /= 10u;
  }
  while (i) put_char(buf[--i]);
}

static inline void print_hex(uint32_t v) {
  static const char digits[] = "0123456789abcdef";
  print_str("0x");
  for (int i = 28; i >= 0; i -= 4) put_char(digits[(v >> i) & 0xf]);
}

typedef struct {
  uint32_t cycle, instret, ldstall, flush, cf, cftaken, br, brtaken, btbhit,
      btbright;
} counters_t;

static inline counters_t read_counters(void) {
  counters_t c;
  c.cycle = rd_cycle();
  c.instret = rd_instret();
  c.ldstall = rd_ldstall();
  c.flush = rd_flush();
  c.cf = rd_cf();
  c.cftaken = rd_cftaken();
  c.br = rd_br();
  c.brtaken = rd_brtaken();
  c.btbhit = rd_btbhit();
  c.btbright = rd_btbright();
  return c;
}

/* Print the delta of two counter snapshots as one machine-parsable line. */
static inline void report_bench(const char *name, counters_t a, counters_t b,
                                uint32_t checksum) {
  print_str("BENCH ");
  print_str(name);
  print_str(" cycles=");
  print_uint(b.cycle - a.cycle);
  print_str(" instret=");
  print_uint(b.instret - a.instret);
  print_str(" ldstall=");
  print_uint(b.ldstall - a.ldstall);
  print_str(" flush=");
  print_uint(b.flush - a.flush);
  print_str(" cf=");
  print_uint(b.cf - a.cf);
  print_str(" cftaken=");
  print_uint(b.cftaken - a.cftaken);
  print_str(" br=");
  print_uint(b.br - a.br);
  print_str(" brtaken=");
  print_uint(b.brtaken - a.brtaken);
  print_str(" btbhit=");
  print_uint(b.btbhit - a.btbhit);
  print_str(" btbright=");
  print_uint(b.btbright - a.btbright);
  print_str(" checksum=");
  print_hex(checksum);
  print_str("\n");
}

#endif
