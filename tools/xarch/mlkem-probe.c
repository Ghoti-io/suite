/*
 * SPDX-License-Identifier: LGPL-3.0-only
 *
 * The ML-KEM-512, ML-KEM-768, ML-KEM-1024 and SHA-3 known answers, as a program, for
 * suite/tools/xarch/mlkem.sh.
 *
 *   mlkem-probe <libs/security/tests/data/vectors>
 *
 * Linked against every object of libs/cutil and libs/security as built for
 * the target, with nothing replaced. It reads libs/security's committed
 * vector files: NIST's ACVP SHA3-256 and SHA3-512 (every AFT case and the
 * Monte Carlo chain), SHAKE128 and SHAKE256, the multi-block SHAKE outputs
 * of shake_squeeze.vec (each taken in one call and squeezed a byte at a
 * time), and the two files of each ML-KEM set: key generation, encapsulation
 * and decapsulation through the deterministic forms of FIPS 203 section 6, the
 * section 7.2 and 7.3 checks, and the same decapsulations and checks through
 * the public calls. Each key pair the key-generation cases give is also
 * used once through the public calls: encapsulated to with the kernel's
 * randomness and decapsulated.
 *
 * It prints one line per file with the cases run and the cases failed, and a
 * sizeof line that the script leaves out of the comparison. The output is
 * the same on every target or something is wrong with that target; the exit
 * status is non-zero if any case failed or a line was too long to read.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <ghoti.io/security/mlkem1024.h>
#include <ghoti.io/security/mlkem512.h>
#include <ghoti.io/security/mlkem768.h>

#include "mlkem/mlkem.h"
#include "sha3/sha3.h"

#define MAX_LINE (1 << 15)
#define MAX_FIELDS 16
#define MAX_MD 100

static char line[MAX_LINE];
static char field[MAX_FIELDS][MAX_LINE];
static char key[MAX_FIELDS][16];
static char md[MAX_MD][MAX_LINE / 4];
static int fields;
static int mds;
static int in_case;
static unsigned long cases;
static unsigned long failed;
static int broken;

static const char * get(const char * k) {
  int i;

  for (i = 0; i < fields; i++) {
    if (strcmp(key[i], k) == 0) {
      return field[i];
    }
  }
  return NULL;
}

/* Lowercase hex, or "-" for empty, into a buffer the caller frees. */
static unsigned char * hex(const char * t, size_t * n) {
  size_t len;
  size_t i;
  unsigned char * o;

  if (t == NULL) {
    broken = 1;
    *n = 0;
    return calloc(1, 1);
  }
  if (strcmp(t, "-") == 0) {
    *n = 0;
    return calloc(1, 1);
  }
  len = strlen(t);
  o = calloc(len / 2 + 1, 1);
  if (o == NULL || len % 2 != 0) {
    broken = 1;
    *n = 0;
    return o != NULL ? o : calloc(1, 1);
  }
  for (i = 0; i < len / 2; i++) {
    unsigned v;
    if (sscanf(t + 2 * i, "%2x", &v) != 1) {
      broken = 1;
    }
    o[i] = (unsigned char)v;
  }
  *n = len / 2;
  return o;
}

static void verdict(int ok) {
  cases++;
  if (!ok) {
    failed++;
  }
}

/* One parameter set's internal parameters and public calls. */
typedef struct {
  const MlkemParams * p;
  GSEC_Result (*encaps)(const void *, size_t, void *, void *);
  GSEC_Result (*decaps)(const void *, size_t, const void *, size_t, void *);
} Set;

static const Set set512 = {
  &mlkem512_params, gsec_mlkem512_encaps, gsec_mlkem512_decaps};
static const Set set768 = {
  &mlkem768_params, gsec_mlkem768_encaps, gsec_mlkem768_decaps};
static const Set set1024 = {
  &mlkem1024_params, gsec_mlkem1024_encaps, gsec_mlkem1024_decaps};

static void mlkem_case(const Set * set) {
  const MlkemParams * p = set->p;
  const char * kind = get("kind");
  static unsigned char ek[MLKEM_MAX_EK_LEN];
  static unsigned char dk[MLKEM_MAX_DK_LEN];
  static unsigned char ct[MLKEM_MAX_CT_LEN];
  unsigned char k[MLKEM_SS_LEN];
  unsigned char k2[MLKEM_SS_LEN];
  size_t a;
  size_t b;
  size_t c;
  size_t d;

  if (kind == NULL) {
    broken = 1;
    return;
  }
  if (strcmp(kind, "keygen") == 0) {
    unsigned char * x = hex(get("d"), &a);
    unsigned char * y = hex(get("z"), &b);
    unsigned char * w = hex(get("ek"), &c);
    unsigned char * v = hex(get("dk"), &d);
    mlkem_keygen_internal(p, x, y, ek, dk);
    verdict(c == p->ek_len && d == p->dk_len && memcmp(ek, w, c) == 0 &&
        memcmp(dk, v, d) == 0);
    /* And the pair through the public calls, with the kernel's m. */
    verdict(set->encaps(ek, p->ek_len, ct, k) == GSEC_OK &&
        set->decaps(dk, p->dk_len, ct, p->ct_len, k2) == GSEC_OK &&
        memcmp(k, k2, sizeof k) == 0);
    free(x);
    free(y);
    free(w);
    free(v);
  } else if (strcmp(kind, "encaps") == 0) {
    unsigned char * x = hex(get("ek"), &a);
    unsigned char * y = hex(get("m"), &b);
    unsigned char * w = hex(get("c"), &c);
    unsigned char * v = hex(get("k"), &d);
    if (a == p->ek_len && b == 32) {
      mlkem_encaps_internal(p, x, y, k, ct);
      verdict(c == p->ct_len && d == sizeof k && memcmp(ct, w, c) == 0 &&
          memcmp(k, v, d) == 0);
    } else {
      broken = 1;
    }
    free(x);
    free(y);
    free(w);
    free(v);
  } else if (strcmp(kind, "decaps") == 0) {
    unsigned char * x = hex(get("dk"), &a);
    unsigned char * y = hex(get("c"), &b);
    unsigned char * v = hex(get("k"), &d);
    if (a == p->dk_len && b == p->ct_len && d == sizeof k) {
      mlkem_decaps_internal(p, x, y, k);
      verdict(memcmp(k, v, d) == 0);
      verdict(set->decaps(x, a, y, b, k2) == GSEC_OK &&
          memcmp(k2, v, d) == 0);
    } else {
      broken = 1;
    }
    free(x);
    free(y);
    free(v);
  } else if (strcmp(kind, "ek-check") == 0) {
    const char * expect = get("expect");
    unsigned char * x = hex(get("ek"), &a);
    int ok = expect != NULL && strcmp(expect, "ok") == 0;
    verdict(a == p->ek_len && mlkem_check_ek(p, x) == ok);
    verdict(set->encaps(x, a, ct, k) ==
        (ok ? GSEC_OK : GSEC_ERR_CORRUPT));
    free(x);
  } else if (strcmp(kind, "dk-check") == 0) {
    const char * expect = get("expect");
    unsigned char * x = hex(get("dk"), &a);
    int ok = expect != NULL && strcmp(expect, "ok") == 0;
    memset(ct, 0, sizeof ct);
    verdict(a == p->dk_len && mlkem_check_dk(p, x) == ok);
    verdict(set->decaps(x, a, ct, p->ct_len, k) ==
        (ok ? GSEC_OK : GSEC_ERR_CORRUPT));
    free(x);
  } else {
    broken = 1;
  }
}

typedef void (*Xof)(const unsigned char *, size_t, unsigned char *, size_t);

static void hash_case(const char * prim) {
  static unsigned char out[8192];
  static unsigned char chain[64];
  const char * kind = get("kind");
  unsigned char * msg;
  unsigned char * want;
  size_t n;
  size_t m;

  if (strcmp(prim, "shake_squeeze") == 0) {
    const char * fn = get("fn");
    int is128 = fn != NULL && strcmp(fn, "shake128") == 0;
    size_t rate = is128 ? SHAKE128_RATE : SHAKE256_RATE;
    Sha3 s;
    size_t i;
    msg = hex(get("msg"), &n);
    want = hex(get("md"), &m);
    if (m > sizeof out) {
      broken = 1;
    } else {
      (is128 ? shake128 : shake256)(msg, n, out, m);
      verdict(memcmp(out, want, m) == 0);
      sha3_init(&s, rate, SHAKE_DOMAIN);
      sha3_absorb(&s, msg, n);
      sha3_finish(&s);
      for (i = 0; i < m; i++) {
        sha3_squeeze(&s, out + i, 1);
      }
      sha3_wipe(&s);
      verdict(memcmp(out, want, m) == 0);
    }
    free(msg);
    free(want);
    return;
  }
  if (kind == NULL) {
    broken = 1;
    return;
  }
  msg = hex(get("msg"), &n);
  if (strcmp(kind, "mct") == 0) {
    /* MD[i] = H(MD[i-1]), a thousand times per checkpoint. */
    size_t len = strcmp(prim, "sha3_256") == 0 ? 32 : 64;
    int i;
    int j;
    int ok = mds == MAX_MD && n == len;
    if (n <= sizeof chain) {
      memcpy(chain, msg, n);
    }
    for (i = 0; ok && i < mds; i++) {
      size_t w;
      unsigned char * cp = hex(md[i], &w);
      for (j = 0; j < 1000; j++) {
        if (len == 32) {
          sha3_256(chain, len, chain);
        } else {
          sha3_512(chain, len, chain);
        }
      }
      ok = w == len && memcmp(chain, cp, len) == 0;
      free(cp);
    }
    verdict(ok);
    free(msg);
    return;
  }
  want = hex(mds > 0 ? md[0] : NULL, &m);
  if (strcmp(prim, "sha3_256") == 0) {
    sha3_256(msg, n, out);
  } else if (strcmp(prim, "sha3_512") == 0) {
    sha3_512(msg, n, out);
  } else {
    const char * outlen = get("outlen");
    unsigned long bits = outlen != NULL ? strtoul(outlen, NULL, 10) : 0;
    unsigned r = (unsigned)(bits % 8);
    Xof fn = strcmp(prim, "shake128") == 0 ? shake128 : shake256;
    if (m == 0 || m > sizeof out || (bits + 7) / 8 != m) {
      broken = 1;
      free(msg);
      free(want);
      return;
    }
    fn(msg, n, out, m);
    if (r != 0) {
      out[m - 1] = (unsigned char)((out[m - 1] & ((1u << r) - 1u)) << (8u - r));
    }
  }
  verdict(m > 0 && memcmp(out, want, m) == 0);
  free(msg);
  free(want);
}

static void finish_case(const char * prim) {
  if (in_case) {
    if (strncmp(prim, "mlkem512", 8) == 0) {
      mlkem_case(&set512);
    } else if (strncmp(prim, "mlkem768", 8) == 0) {
      mlkem_case(&set768);
    } else if (strncmp(prim, "mlkem1024", 9) == 0) {
      mlkem_case(&set1024);
    } else {
      hash_case(prim);
    }
  }
  fields = 0;
  mds = 0;
}

static void run(const char * dir, const char * file) {
  char path[1024];
  char prim[64] = "";
  FILE * f;

  cases = 0;
  failed = 0;
  in_case = 0;
  fields = 0;
  mds = 0;
  snprintf(path, sizeof path, "%s/%s.vec", dir, file);
  f = fopen(path, "r");
  if (f == NULL) {
    printf("%s cannot be opened\n", file);
    broken = 1;
    return;
  }
  while (fgets(line, sizeof line, f) != NULL) {
    size_t len = strlen(line);
    char * sp;
    if (len == 0 || line[len - 1] != '\n') {
      printf("%s: a line longer than %d bytes\n", file, MAX_LINE - 2);
      broken = 1;
      break;
    }
    line[--len] = 0;
    if (len == 0 || line[0] == '#') {
      continue;
    }
    sp = strchr(line, ' ');
    if (sp == NULL) {
      broken = 1;
      continue;
    }
    *sp++ = 0;
    if (strcmp(line, "primitive") == 0) {
      snprintf(prim, sizeof prim, "%s", sp);
    } else if (strcmp(line, "case") == 0) {
      finish_case(prim);
      in_case = 1;
    } else if (strcmp(line, "md") == 0 && strcmp(prim, "shake_squeeze") != 0) {
      if (mds < MAX_MD && strlen(sp) < sizeof md[0]) {
        strcpy(md[mds++], sp);
      } else {
        broken = 1;
      }
    } else if (fields < MAX_FIELDS && strlen(line) < sizeof key[0]) {
      strcpy(key[fields], line);
      strcpy(field[fields], sp);
      fields++;
    } else {
      broken = 1;
    }
  }
  finish_case(prim);
  fclose(f);
  printf("%s %lu cases, %lu failed\n", file, cases, failed);
  if (failed != 0 || cases == 0) {
    broken = 1;
  }
}

int main(int argc, char ** argv) {
  static const char * files[] = {"sha3_256", "sha3_512", "shake128",
      "shake256", "shake_squeeze", "mlkem512", "mlkem512_tr1", "mlkem768",
      "mlkem768_tr1", "mlkem1024", "mlkem1024_tr1"};
  unsigned u = 1;
  size_t i;

  if (argc != 2) {
    fprintf(stderr, "usage: mlkem-probe <vectors-dir>\n");
    return 2;
  }
  for (i = 0; i < sizeof files / sizeof files[0]; i++) {
    run(argv[1], files[i]);
  }
  printf("sizeof size_t %u, %s-endian\n", (unsigned)sizeof(size_t),
      *(unsigned char *)&u ? "little" : "big");
  return broken ? 1 : 0;
}
