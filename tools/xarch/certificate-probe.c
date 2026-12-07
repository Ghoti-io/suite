/*
 * SPDX-License-Identifier: LGPL-3.0-only
 *
 * Copyright (C) 2026 Corey Pennycuff
 *
 * This file is part of Ghoti.io Certificate.
 *
 * Ghoti.io Certificate is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Lesser General Public License version 3 as
 * published by the Free Software Foundation.
 */

/*
 * What libs/certificate answers about the NIST PKITS certificates, printed so
 * that every cross target's output can be compared with the host's byte for
 * byte, for suite/tools/xarch/certificate.sh:
 *
 *   parse    every certificate parsed, and its extendedKeyUsage walked by OID
 *            with gcert_x509_eku_next
 *   names    every subject against every issuer and every other subject with
 *            gcert_x509_name_equal (RFC 5280 section 7.1 and RFC 4518), one
 *            digest line per certificate and a count of the equal pairs
 *   chains   every end-entity certificate built to the PKITS trust anchor
 *            from a pool of every other parseable certificate, under four sets
 *            of RFC 5280 section 6.1 policy inputs, with name constraints
 *            applied on the way: the result, the reason, the path and the
 *            policy set
 *
 *   certificate-probe PKITS-CERTS-DIR FIXTURE-CERTS-DIR
 *
 * The first directory is what certificate's tools/pkits/fetch.sh unpacks
 * (tools/pkits/data/certs). The second is certificate's own tests/data/certs:
 * PKITS has no extendedKeyUsage, the fixtures do. Its .der files are parsed
 * and compared by name, never chained.
 *
 * The probe prints what happened; it judges nothing but its own machinery
 * (a file that cannot be read, a count of zero). Whether the host's answers
 * are right is the business of certificate's own tests (tests/unit/test_pkits.cpp);
 * this is whether every target gives the same ones.
 */
#include <ghoti.io/certificate/certificate.h>

#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* 2011-06-01 00:00:00 UTC, inside every PKITS certificate's validity. */
#define WHEN ((int64_t)1306886400)
#define MAXC 512
#define ANCHOR "TrustAnchorRootCertificate.crt"

typedef struct {
  char * name;
  unsigned char * der;
  size_t len;
  GCERT_X509 x;
  GCERT_Result parsed;
  int fixture;  /* from the second directory: parsed and compared, never chained */
} Cert;

static Cert certs[MAXC];
static size_t ncerts;

static int by_name(const void * a, const void * b) {
  return strcmp(((const Cert *)a)->name, ((const Cert *)b)->name);
}

static int read_all(const char * path, unsigned char ** out, size_t * len) {
  FILE * f = fopen(path, "rb");
  long n;
  if (f == NULL || fseek(f, 0, SEEK_END) != 0 || (n = ftell(f)) <= 0 || fseek(f, 0, SEEK_SET) != 0) {
    if (f != NULL) {
      fclose(f);
    }
    return 0;
  }
  *out = malloc((size_t)n);
  if (*out == NULL || fread(*out, 1, (size_t)n, f) != (size_t)n) {
    fclose(f);
    return 0;
  }
  fclose(f);
  *len = (size_t)n;
  return 1;
}

/* Every file in DIR whose name ends in EXT. */
static int load_dir(const char * dir, const char * ext, int fixture) {
  DIR * d = opendir(dir);
  struct dirent * e;
  size_t el = strlen(ext);
  if (d == NULL) {
    fprintf(stderr, "cannot open %s\n", dir);
    return 0;
  }
  while ((e = readdir(d)) != NULL) {
    size_t n = strlen(e->d_name);
    char path[1024];
    if (n <= el || strcmp(e->d_name + n - el, ext) != 0) {
      continue;
    }
    if (ncerts == MAXC) {
      fprintf(stderr, "more than %d certificates\n", MAXC);
      closedir(d);
      return 0;
    }
    snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
    certs[ncerts].name = malloc(n + 3);
    if (certs[ncerts].name == NULL || !read_all(path, &certs[ncerts].der, &certs[ncerts].len)) {
      fprintf(stderr, "cannot read %s\n", path);
      closedir(d);
      return 0;
    }
    snprintf(certs[ncerts].name, n + 3, "%s%s", fixture ? "f:" : "", e->d_name);
    certs[ncerts].fixture = fixture;
    ncerts++;
  }
  closedir(d);
  return 1;
}

static uint64_t fnv(uint64_t h, unsigned v) {
  h ^= v;
  return h * UINT64_C(1099511628211);
}

static void hex(const unsigned char * p, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    printf("%02x", p[i]);
  }
}

static int oid_cmp(const void * a, const void * b) {
  const unsigned char * const * x = a;
  const unsigned char * const * y = b;
  /* Each entry is a pointer to a length-prefixed copy: [len][bytes]. */
  size_t lx = (*x)[0];
  size_t ly = (*y)[0];
  int c = memcmp(*x + 1, *y + 1, lx < ly ? lx : ly);
  return c != 0 ? c : (lx > ly) - (lx < ly);
}

static const unsigned char P1[] = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x02, 0x01, 0x30, 0x01};
static const unsigned char P2[] = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x02, 0x01, 0x30, 0x02};

int main(int argc, char ** argv) {
  size_t i;
  size_t j;
  size_t anchor = MAXC;
  size_t equal_pairs = 0;
  size_t chains = 0;
  size_t accepted = 0;
  size_t with_policies = 0;
  GCERT_TrustStore * store = NULL;
  GCERT_Limits limits;
  const void * pool[MAXC];
  size_t pool_lens[MAXC];
  size_t pool_from[MAXC];
  size_t npool = 0;

  if (argc != 3) {
    fprintf(stderr, "usage: certificate-probe PKITS-CERTS-DIR FIXTURE-CERTS-DIR\n");
    return 2;
  }
  if (!load_dir(argv[1], ".crt", 0) || !load_dir(argv[2], ".der", 1)) {
    return 2;
  }
  if (ncerts < 400) {
    fprintf(stderr, "only %zu certificates: not the PKITS set\n", ncerts);
    return 2;
  }
  qsort(certs, ncerts, sizeof certs[0], by_name);
  printf("sizeof size_t %zu\n", sizeof(size_t));

  /* parse, and extendedKeyUsage by OID */
  for (i = 0; i < ncerts; i++) {
    Cert * c = &certs[i];
    c->parsed = gcert_x509_parse(c->der, c->len, &c->x);
    printf("parse %s rc=%d", c->name, (int)c->parsed);
    if (c->parsed == GCERT_OK) {
      size_t cursor = 0;
      const unsigned char * oid;
      size_t olen;
      GCERT_Result r;
      printf(" ca=%d", c->x.ca);
      while ((r = gcert_x509_eku_next(&c->x, &cursor, &oid, &olen)) == GCERT_OK) {
        printf(" eku=");
        hex(oid, olen);
      }
      if (r != GCERT_ERR_FORMAT) {
        printf(" eku-end=%d", (int)r);
      }
    }
    printf("\n");
    if (strcmp(c->name, ANCHOR) == 0) {
      anchor = i;
    }
  }
  if (anchor == MAXC || certs[anchor].parsed != GCERT_OK) {
    fprintf(stderr, "no parseable %s\n", ANCHOR);
    return 2;
  }

  /* names: subject against issuer and against subject, every pair */
  for (i = 0; i < ncerts; i++) {
    uint64_t h = UINT64_C(1469598103934665603);
    if (certs[i].parsed != GCERT_OK) {
      continue;
    }
    for (j = 0; j < ncerts; j++) {
      GCERT_Result a;
      GCERT_Result b;
      if (certs[j].parsed != GCERT_OK) {
        continue;
      }
      a = gcert_x509_name_equal(certs[i].x.subject, certs[i].x.subject_len,
          certs[j].x.issuer, certs[j].x.issuer_len);
      b = gcert_x509_name_equal(certs[i].x.subject, certs[i].x.subject_len,
          certs[j].x.subject, certs[j].x.subject_len);
      h = fnv(fnv(h, (unsigned)a), (unsigned)b);
      equal_pairs += (a == GCERT_OK) + (b == GCERT_OK);
    }
    printf("names %s %016llx\n", certs[i].name, (unsigned long long)h);
  }

  /* chains */
  gcert_limits_default(&limits);
  limits.max_chain_pool = MAXC;
  if (gcert_trust_new(NULL, &limits, &store) != GCERT_OK ||
      gcert_trust_add_der(store, certs[anchor].der, certs[anchor].len) != GCERT_OK) {
    fprintf(stderr, "cannot make the trust store\n");
    return 2;
  }
  for (i = 0; i < ncerts; i++) {
    if (i == anchor || certs[i].fixture || certs[i].parsed != GCERT_OK ||
        strstr(certs[i].name, "EE") != NULL) {
      continue;
    }
    pool[npool] = certs[i].der;
    pool_lens[npool] = certs[i].len;
    pool_from[npool] = i;
    npool++;
  }
  for (i = 0; i < ncerts; i++) {
    static const unsigned char * one[] = {P1};
    static const size_t one_len[] = {sizeof P1};
    static const unsigned char * two[] = {P1, P2};
    static const size_t two_len[] = {sizeof P1, sizeof P2};
    GCERT_PolicyInputs in[4];
    int k;
    if (certs[i].fixture || strstr(certs[i].name, "EE") == NULL) {
      continue;
    }
    memset(in, 0, sizeof in);
    in[1].initial_explicit_policy = 1;
    in[2].initial_policies = one;
    in[2].initial_policy_lens = one_len;
    in[2].initial_policy_count = 1;
    in[2].initial_explicit_policy = 1;
    in[3].initial_policies = two;
    in[3].initial_policy_lens = two_len;
    in[3].initial_policy_count = 2;
    in[3].initial_explicit_policy = 1;
    in[3].initial_policy_mapping_inhibit = 1;
    in[3].initial_any_policy_inhibit = 1;
    for (k = 0; k < 4; k++) {
      GCERT_Chain chain;
      GCERT_PolicySet set;
      GCERT_Result r;
      size_t m;
      memset(&set, 0, sizeof set);
      r = gcert_chain_build_policy(store, certs[i].der, certs[i].len, pool, pool_lens, npool,
          WHEN, 0, k == 0 ? NULL : &in[k], &limits, &chain, &set);
      chains++;
      printf("chain %s in%d rc=%d failure=%d", certs[i].name, k, (int)r, (int)chain.failure);
      if (r == GCERT_OK) {
        const unsigned char * sorted[GCERT_X509_POLICY_SET_MAX];
        unsigned char copy[GCERT_X509_POLICY_SET_MAX][64];
        size_t cursor = 0;
        size_t n = 0;
        const unsigned char * oid;
        size_t olen;
        accepted++;
        printf(" path=");
        for (m = 0; m < chain.mid_count; m++) {
          printf("%s%s", m == 0 ? "" : ",", certs[pool_from[chain.mid[m]]].name);
        }
        printf(" any=%d explicit=%d", set.any_policy, set.explicit_policy);
        while (gcert_policy_set_next(&set, &cursor, &oid, &olen) == GCERT_OK && n < GCERT_X509_POLICY_SET_MAX) {
          if (olen > 63) {
            olen = 63;
          }
          copy[n][0] = (unsigned char)olen;
          memcpy(copy[n] + 1, oid, olen);
          sorted[n] = copy[n];
          n++;
        }
        qsort(sorted, n, sizeof sorted[0], oid_cmp);
        for (m = 0; m < n; m++) {
          printf(" policy=");
          hex(sorted[m] + 1, sorted[m][0]);
        }
        with_policies += n != 0;
      }
      printf("\n");
    }
  }
  gcert_trust_free(store);
  printf("summary certificates=%zu pool=%zu equal-name-pairs=%zu chains=%zu accepted=%zu "
      "accepted-with-policies=%zu\n", ncerts, npool, equal_pairs, chains, accepted, with_policies);
  for (i = 0; i < ncerts; i++) {
    free(certs[i].name);
    free(certs[i].der);
  }
  return 0;
}
