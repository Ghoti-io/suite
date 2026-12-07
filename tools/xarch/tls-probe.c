/*
 * The RFC 8448 known answers, as a program, for suite/tools/xarch/tls.sh.
 *
 * Reads the two vector files tools/extract-rfc8448.py wrote from the pinned
 * RFC text, drives libs/tls's client through the simple 1-RTT trace and the
 * HelloRetryRequest trace (whole, and one byte at a time), compares every
 * secret, the second ClientHello and the client's Finished with the RFC's
 * values; seals and opens the RFC's records, handshake and application, in
 * both directions; drives the server with the RFC's ClientHello and checks its
 * flight, as a message and as records, against the RFC; and runs a real client
 * against a real server over a loopback with the stream split at several
 * sizes; checks RFC 8448's resumed handshake (the PSK a ticket stands for, the
 * binder, and every secret after them), rebuilds the RFC's NewSessionTicket and
 * ServerHello with its PSK, and runs a real client and server through a full
 * handshake, a ticket and a resumption; and RFC 8448's 0-RTT trace (the early
 * secret, key and IV, and the sealed early record and EndOfEarlyData) and a real
 * client and server resuming with early data: delivered once and read apart
 * from ordinary data, or, after a HelloRetryRequest, refused and handed back.
 * Then TLS 1.2: the OpenSSL handshakes recorded in DIR/../trace12, every record
 * opened and sealed again byte for byte and both Finished messages computed,
 * and a real TLS 1.2 client and server for each suite, through a full
 * handshake with a ticket and a resumption from it. Then client
 * authentication in both versions: required and given, declined, refused for
 * an empty Certificate, a ticket carrying the identity resumed, the client's
 * CertificateVerify verified by the probe over the transcript it rebuilds,
 * and TLS 1.3 post-handshake authentication after a KeyUpdate.
 * It prints one line per check. The output is the same on every target
 * or something is wrong with that target, which is what the script compares;
 * the exit status is non-zero if any check failed.
 *
 *   tls-probe DIR     DIR holds simple-1rtt.vec, hrr.vec and resumed.vec; DIR/../pki the
 *                     test credentials, client-leaf and client-ca among them; DIR/../trace12 the recorded TLS 1.2 handshakes
 */

#include <ghoti.io/tls/tls.h>
#include <ghoti.io/security/security.h>

#include "client/client_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAXV 400

typedef struct {
  char * key[MAXV];
  unsigned char * val[MAXV];
  size_t len[MAXV];
  int n;
} Vec;

static int failures = 0;

static void check(int ok, const char * what) {
  printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  if (!ok) {
    failures++;
  }
}

static int hexval(int c) {
  return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

static int load(Vec * v, const char * dir, const char * name) {
  char path[1024];
  char * line = NULL;
  size_t cap = 0;
  FILE * f;

  snprintf(path, sizeof path, "%s/%s.vec", dir, name);
  f = fopen(path, "r");
  if (f == NULL) {
    fprintf(stderr, "cannot open %s\n", path);
    return 0;
  }
  memset(v, 0, sizeof *v);
  while (getline(&line, &cap, f) > 0) {
    char * sp;
    size_t n, i;

    if (line[0] == '#' || line[0] == '\n') {
      continue;
    }
    sp = strchr(line, ' ');
    if (sp == NULL || v->n >= MAXV) {
      continue;
    }
    *sp++ = 0;
    n = strlen(sp);
    while (n > 0 && (sp[n - 1] == '\n' || sp[n - 1] == '\r')) {
      sp[--n] = 0;
    }
    v->key[v->n] = strdup(line);
    v->val[v->n] = malloc(n / 2 + 1);
    for (i = 0; i + 1 < n; i += 2) {
      v->val[v->n][i / 2] = (unsigned char)(hexval(sp[i]) * 16 + hexval(sp[i + 1]));
    }
    v->len[v->n] = n / 2;
    v->n++;
  }
  free(line);
  fclose(f);
  return 1;
}

static const unsigned char * get(const Vec * v, const char * key, size_t * len) {
  int i;

  for (i = 0; i < v->n; i++) {
    if (strcmp(v->key[i], key) == 0) {
      *len = v->len[i];
      return v->val[i];
    }
  }
  fprintf(stderr, "no vector %s\n", key);
  failures++;
  *len = 0;
  return (const unsigned char *)"";
}

static int same(const Vec * v, const char * key, const void * got, size_t got_len) {
  size_t n;
  const unsigned char * want = get(v, key, &n);

  return n == got_len && n != 0 && memcmp(want, got, n) == 0;
}

typedef struct {
  const unsigned char * scalar;
  size_t len;
} Random;

static GTLS_Result rnd(void * user, void * out, size_t n) {
  Random * r = user;

  if (r->len != n) {
    return GTLS_ERR_IO;
  }
  memcpy(out, r->scalar, n);
  return GTLS_OK;
}

static GTLS_Result accept_chain(void * u, const GTLS_Conn * c,
    const GTLS_CertificateMsg * m, int64_t t) {
  (void)u;
  (void)c;
  (void)m;
  (void)t;
  return GTLS_OK;
}

static int feed(GTLS_Conn * c, GTLS_Epoch e, const unsigned char * p, size_t n, size_t chunk) {
  size_t at;

  if (chunk == 0) {
    return gtls_conn_feed(c, e, p, n, 1700000000) == GTLS_OK;
  }
  for (at = 0; at < n; at += chunk) {
    size_t m = n - at < chunk ? n - at : chunk;
    if (gtls_conn_feed(c, e, p + at, m, 1700000000) != GTLS_OK) {
      return 0;
    }
  }
  return 1;
}

static int pending_is(GTLS_Conn * c, GTLS_Epoch e, const unsigned char * want, size_t n) {
  const unsigned char * p = NULL;
  size_t len = 0;

  if (gtls_conn_pending_output(c, e, &p, &len) != GTLS_OK) {
    return 0;
  }
  return len == n && (n == 0 || memcmp(p, want, n) == 0);
}

static void drain(GTLS_Conn * c, GTLS_Epoch e) {
  const unsigned char * p = NULL;
  size_t len = 0;

  if (gtls_conn_pending_output(c, e, &p, &len) == GTLS_OK) {
    (void)gtls_conn_consume_output(c, e, len);
  }
}

static void trace(const char * dir, const char * file, int hrr, size_t chunk) {
  Vec v;
  GCERT_TrustStore * trust = NULL;
  GTLS_ContextConfig cfg;
  GTLS_Context * ctx = NULL;
  GTLS_Conn * c = NULL;
  Random r;
  char name[160];
  size_t n, m;
  const unsigned char * ch1;
  const unsigned char * x25519;
  const unsigned char * p256;
  const unsigned char * flight;
  unsigned char secret[GTLS_HASH_MAX];
  size_t slen = 0;

  if (!load(&v, dir, file)) {
    failures++;
    return;
  }
  ch1 = get(&v, "client.construct-a-clienthello-handshake-message.clienthello", &n);
  x25519 = get(&v, "client.create-an-ephemeral-x25519-key-pair.private-key", &m);
  p256 = hrr ? get(&v, "client.create-an-ephemeral-p-256-key-pair.private-key", &m) : x25519;
  flight = NULL;
  gcert_trust_new(NULL, NULL, &trust);
  gtls_context_config_default(&cfg);
  cfg.trust = trust;
  gtls_context_new(NULL, &cfg, &ctx);
  gtls_conn_new(ctx, "server", 6, &c);
  r.scalar = p256;
  r.len = 32;
  gtls_conn_set_hooks(c, rnd, &r, accept_chain, NULL);

  snprintf(name, sizeof name, "%s chunk %zu", file, chunk);
  check(gtls_conn_start_raw(c, ch1, n, x25519) == GTLS_OK, "start with the RFC's ClientHello");
  check(pending_is(c, GTLS_EPOCH_INITIAL, ch1, n), "the ClientHello goes out as the RFC has it");
  drain(c, GTLS_EPOCH_INITIAL);
  if (hrr) {
    const unsigned char * msg = get(&v, "server.construct-a-serverhello-handshake-message.serverhello", &n);
    check(feed(c, GTLS_EPOCH_INITIAL, msg, n, chunk), "HelloRetryRequest accepted");
    ch1 = get(&v, "client.construct-a-clienthello-handshake-message@2.clienthello", &n);
    check(pending_is(c, GTLS_EPOCH_INITIAL, ch1, n), "the second ClientHello is the RFC's, byte for byte");
    drain(c, GTLS_EPOCH_INITIAL);
    msg = get(&v, "server.construct-a-serverhello-handshake-message@2.serverhello", &n);
    check(feed(c, GTLS_EPOCH_INITIAL, msg, n, chunk), "ServerHello accepted");
    flight = get(&v, "server.send-handshake-record@3.payload", &n);
  } else {
    const unsigned char * msg = get(&v, "server.construct-a-serverhello-handshake-message.serverhello", &n);
    check(feed(c, GTLS_EPOCH_INITIAL, msg, n, chunk), "ServerHello accepted");
    flight = get(&v, "server.send-handshake-record@2.payload", &n);
  }
  gtls_conn_debug_secret(c, GTLS_SECRET_HANDSHAKE, secret, sizeof secret, &slen);
  check(same(&v, "server.extract-secret-handshake.secret", secret, slen), "handshake secret");
  gtls_conn_debug_secret(c, GTLS_SECRET_CLIENT_HS, secret, sizeof secret, &slen);
  check(same(&v, "server.derive-secret-tls13-c-hs-traffic.expanded", secret, slen), "client handshake traffic secret");
  gtls_conn_debug_secret(c, GTLS_SECRET_SERVER_HS, secret, sizeof secret, &slen);
  check(same(&v, "server.derive-secret-tls13-s-hs-traffic.expanded", secret, slen), "server handshake traffic secret");
  check(feed(c, GTLS_EPOCH_HANDSHAKE, flight, n, chunk), "EncryptedExtensions through Finished accepted");
  check(gtls_conn_is_connected(c), "connected");
  {
    const unsigned char * fin = get(&v, "client.construct-a-finished-handshake-message.finished", &m);
    check(pending_is(c, GTLS_EPOCH_HANDSHAKE, fin, m), "the client's Finished is the RFC's");
  }
  gtls_conn_debug_secret(c, GTLS_SECRET_MASTER, secret, sizeof secret, &slen);
  check(same(&v, "server.extract-secret-master.secret", secret, slen), "master secret");
  gtls_conn_debug_secret(c, GTLS_SECRET_CLIENT_AP, secret, sizeof secret, &slen);
  check(same(&v, "server.derive-secret-tls13-c-ap-traffic.expanded", secret, slen), "client application traffic secret");
  gtls_conn_debug_secret(c, GTLS_SECRET_SERVER_AP, secret, sizeof secret, &slen);
  check(same(&v, "server.derive-secret-tls13-s-ap-traffic.expanded", secret, slen), "server application traffic secret");
  {
    unsigned char key[GTLS_KEY_MAX], iv[GTLS_IV_LEN];
    gtls_traffic_keys(gtls_conn_suite(c), secret, key, iv);
    check(same(&v, "server.derive-write-traffic-keys-for-application-data.key-expanded", key, 16) &&
        same(&v, "server.derive-write-traffic-keys-for-application-data.iv-expanded", iv, 12),
        "application key and IV");
  }
  (void)name;
  gtls_conn_free(c);
  gtls_context_free(ctx);
  gcert_trust_free(trust);
}

/* ---------------------------------------------------------------- records */

static int open_expect(GTLS_RecordKeys * k, const Vec * v, const char * record, const char * payload,
    unsigned type) {
  size_t rn, pn;
  const unsigned char * rec = get(v, record, &rn);
  const unsigned char * want = get(v, payload, &pn);
  unsigned char out[GTLS_RECORD_CIPHER_MAX];
  size_t n = 0;
  unsigned t = 0;

  if (rn < 5 || gtls_record_open(k, rec, rec + 5, rn - 5, 64, out, &n, &t) != GTLS_OK) {
    return 0;
  }
  return n == pn && t == type && memcmp(out, want, n) == 0;
}

static int seal_expect(GTLS_RecordKeys * k, const Vec * v, const char * record, const char * payload,
    unsigned type) {
  size_t rn, pn;
  const unsigned char * rec = get(v, record, &rn);
  const unsigned char * pt = get(v, payload, &pn);
  GTLS_Buf b;
  int ok;

  gtls_buf_init(&b, NULL, 1u << 16);
  ok = gtls_record_seal(k, type, pt, pn, 0, &b) == GTLS_OK && b.len == rn && memcmp(b.data, rec, rn) == 0;
  gtls_buf_free(&b);
  return ok;
}

static GTLS_RecordKeys keys_of(const Vec * v, const char * prefix) {
  char name[200];
  GTLS_RecordKeys k;
  size_t n;
  const unsigned char * key;
  const unsigned char * iv;

  snprintf(name, sizeof name, "%s.key-expanded", prefix);
  key = get(v, name, &n);
  snprintf(name, sizeof name, "%s.iv-expanded", prefix);
  iv = get(v, name, &n);
  memset(&k, 0, sizeof k);
  (void)gtls_record_keys_from_raw(&k, GTLS_SUITE_AES_128_GCM_SHA256, key, iv, 0);
  return k;
}

static void records(const char * dir) {
  Vec v;
  GTLS_RecordKeys k;

  if (!load(&v, dir, "simple-1rtt")) {
    failures++;
    return;
  }
  k = keys_of(&v, "server.derive-write-traffic-keys-for-handshake-data");
  check(seal_expect(&k, &v, "server.send-handshake-record@2.complete-record",
            "server.send-handshake-record@2.payload", GTLS_CT_HANDSHAKE), "the server's handshake record, sealed");
  k = keys_of(&v, "server.derive-write-traffic-keys-for-handshake-data");
  check(open_expect(&k, &v, "server.send-handshake-record@2.complete-record",
            "server.send-handshake-record@2.payload", GTLS_CT_HANDSHAKE), "the server's handshake record, opened");
  k = keys_of(&v, "server.derive-read-traffic-keys-for-handshake-data");
  check(seal_expect(&k, &v, "client.send-handshake-record@2.complete-record",
            "client.send-handshake-record@2.payload", GTLS_CT_HANDSHAKE), "the client's Finished record, sealed");
  k = keys_of(&v, "client.derive-write-traffic-keys-for-application-data");
  check(seal_expect(&k, &v, "client.send-application-data-record.complete-record",
            "client.send-application-data-record.payload", GTLS_CT_APPLICATION_DATA), "the client's data record, sealed");
  check(seal_expect(&k, &v, "client.send-alert-record.complete-record", "client.send-alert-record.payload",
            GTLS_CT_ALERT), "the client's alert record, the second under its key");
  k = keys_of(&v, "server.derive-write-traffic-keys-for-application-data");
  check(seal_expect(&k, &v, "server.send-handshake-record@3.complete-record",
            "server.send-handshake-record@3.payload", GTLS_CT_HANDSHAKE), "the server's ticket record, sealed");
  check(seal_expect(&k, &v, "server.send-application-data-record.complete-record",
            "server.send-application-data-record.payload", GTLS_CT_APPLICATION_DATA), "the server's data record, sealed");
  check(seal_expect(&k, &v, "server.send-alert-record.complete-record", "server.send-alert-record.payload",
            GTLS_CT_ALERT), "the server's alert record, the third under its key");
  k = keys_of(&v, "server.derive-write-traffic-keys-for-application-data");
  check(open_expect(&k, &v, "server.send-handshake-record@3.complete-record",
            "server.send-handshake-record@3.payload", GTLS_CT_HANDSHAKE) &&
      open_expect(&k, &v, "server.send-application-data-record.complete-record",
            "server.send-application-data-record.payload", GTLS_CT_APPLICATION_DATA) &&
      open_expect(&k, &v, "server.send-alert-record.complete-record", "server.send-alert-record.payload",
            GTLS_CT_ALERT), "the server's three application records, opened in order");
}

/* ------------------------------------------------------------ the RFC server */

static unsigned char * slurp(const char * dir, const char * name, size_t * len) {
  char path[1024];
  FILE * f;
  unsigned char * buf;
  long n;

  snprintf(path, sizeof path, "%s/../pki/%s", dir, name);
  f = fopen(path, "rb");
  if (f == NULL) {
    fprintf(stderr, "cannot open %s\n", path);
    failures++;
    return NULL;
  }
  fseek(f, 0, SEEK_END);
  n = ftell(f);
  fseek(f, 0, SEEK_SET);
  buf = malloc((size_t)n);
  if (buf == NULL || fread(buf, 1, (size_t)n, f) != (size_t)n) {
    failures++;
  }
  fclose(f);
  *len = (size_t)n;
  return buf;
}

typedef struct {
  const unsigned char * chunk[2];
  size_t len[2];
  int draws;
} ServerRandom;

static GTLS_Result server_rnd(void * user, void * out, size_t n) {
  ServerRandom * r = user;
  int d = r->draws++;

  if (d > 1 || r->len[d] != n) {
    return GTLS_ERR_IO;
  }
  memcpy(out, r->chunk[d], n);
  return GTLS_OK;
}

typedef struct {
  GCERT_X509 leaf;
  const unsigned char * sig;
  size_t sig_len;
  int verified;
} RfcSigner;

static GTLS_Result rfc_sign(void * user, const GTLS_Conn * c, unsigned scheme, const unsigned char * content,
    size_t n, unsigned char * out, size_t cap, size_t * len) {
  RfcSigner * s = user;

  (void)c;
  s->verified = gcert_x509_verify_signature(&s->leaf, (GCERT_SigScheme)scheme, content, n, s->sig,
      s->sig_len) == GCERT_OK;
  if (s->sig_len > cap) {
    return GTLS_ERR_LIMIT;
  }
  memcpy(out, s->sig, s->sig_len);
  *len = s->sig_len;
  return GTLS_OK;
}

static int stream_is(GTLS_Conn * c, const unsigned char * a, size_t an, const unsigned char * b, size_t bn) {
  const unsigned char * p = NULL;
  size_t n = 0;
  int ok;

  if (gtls_conn_stream_output(c, &p, &n) != GTLS_OK) {
    return 0;
  }
  ok = n == an + bn && memcmp(p, a, an) == 0 && (bn == 0 || memcmp(p + an, b, bn) == 0);
  (void)gtls_conn_stream_consume(c, n);
  return ok;
}

static void rfc_server(const char * dir, int stream_mode, size_t chunk) {
  Vec v;
  size_t cert_len = 0, key_len = 0, n = 0, m = 0, der_len;
  unsigned char * ed_cert = slurp(dir, "ed-leaf.der", &cert_len);
  unsigned char * ed_key = slurp(dir, "ed-leaf.pkcs8", &key_len);
  GCERT_Key * key = NULL;
  GTLS_ContextConfig cfg;
  GTLS_Identity id;
  GTLS_Context * ctx = NULL;
  GTLS_Conn * c = NULL;
  const void * chain[1];
  size_t lens[1];
  const unsigned char * rfc_cert;
  const unsigned char * cv;
  const unsigned char * ee;
  const unsigned char * sh;
  const unsigned char * seam[1];
  size_t seam_len[1];
  ServerRandom rr;
  RfcSigner signer;
  const unsigned char * ch;
  unsigned char secret[GTLS_HASH_MAX];
  size_t slen = 0;

  if (ed_cert == NULL || ed_key == NULL || !load(&v, dir, "simple-1rtt")) {
    failures++;
    return;
  }
  gcert_key_from_pkcs8(NULL, ed_key, key_len, &key);
  gtls_context_config_default(&cfg);
  cfg.role = GTLS_ROLE_SERVER;
  chain[0] = ed_cert;
  lens[0] = cert_len;
  memset(&id, 0, sizeof id);
  id.chain = chain;
  id.chain_lens = lens;
  id.chain_count = 1;
  id.key = key;
  cfg.identities = &id;
  cfg.identity_count = 1;
  check(gtls_context_new(NULL, &cfg, &ctx) == GTLS_OK, "a server context from an identity");
  gtls_conn_new_server(ctx, &c);

  rfc_cert = get(&v, "server.construct-a-certificate-handshake-message.certificate", &n);
  der_len = ((size_t)rfc_cert[8] << 16) | ((size_t)rfc_cert[9] << 8) | rfc_cert[10];
  cv = get(&v, "server.construct-a-certificateverify-handshake-message.certificateverify", &m);
  ee = get(&v, "server.construct-an-encryptedextensions-handshake-message.encryptedextensions", &n);
  sh = get(&v, "server.construct-a-serverhello-handshake-message.serverhello", &m);
  memset(&signer, 0, sizeof signer);
  check(gcert_x509_parse(rfc_cert + 11, der_len, &signer.leaf) == GCERT_OK, "the RFC's certificate parses");
  signer.sig = cv + 8;
  signer.sig_len = ((size_t)cv[6] << 8) | cv[7];
  seam[0] = rfc_cert + 11;
  seam_len[0] = der_len;
  rr.chunk[0] = sh + 6;
  rr.len[0] = 32;
  rr.chunk[1] = get(&v, "server.create-an-ephemeral-x25519-key-pair.private-key", &m);
  rr.len[1] = 32;
  rr.draws = 0;
  gtls_conn_set_hooks(c, server_rnd, &rr, NULL, NULL);
  gtls_conn_set_server_hooks(c, rfc_sign, &signer, seam, seam_len, 1, 0x0804, ee + 6, n - 6 - 4);
  check(gtls_conn_start(c) == GTLS_OK, "the server starts");

  if (!stream_mode) {
    size_t at;

    ch = get(&v, "client.construct-a-clienthello-handshake-message.clienthello", &n);
    for (at = 0; at < n; at += chunk == 0 ? n : chunk) {
      size_t k = chunk == 0 ? n : (n - at < chunk ? n - at : chunk);
      if (gtls_conn_feed(c, GTLS_EPOCH_INITIAL, ch + at, k, 1700000000) != GTLS_OK) {
        failures++;
      }
    }
    sh = get(&v, "server.construct-a-serverhello-handshake-message.serverhello", &n);
    check(pending_is(c, GTLS_EPOCH_INITIAL, sh, n), "the server's ServerHello is the RFC's, byte for byte");
    {
      const unsigned char * fl = get(&v, "server.send-handshake-record@2.payload", &n);
      check(pending_is(c, GTLS_EPOCH_HANDSHAKE, fl, n), "the server's flight is the RFC's, byte for byte");
    }
    check(signer.verified, "the RFC's signature verifies over what the server built");
    gtls_conn_debug_secret(c, GTLS_SECRET_CLIENT_HS, secret, sizeof secret, &slen);
    check(same(&v, "server.derive-secret-tls13-c-hs-traffic.expanded", secret, slen), "server: client handshake secret");
    gtls_conn_debug_secret(c, GTLS_SECRET_SERVER_AP, secret, sizeof secret, &slen);
    check(same(&v, "server.derive-secret-tls13-s-ap-traffic.expanded", secret, slen), "server: server application secret");
    {
      const unsigned char * fin = get(&v, "client.send-handshake-record@2.payload", &n);
      size_t at2;
      for (at2 = 0; at2 < n; at2 += chunk == 0 ? n : chunk) {
        size_t k = chunk == 0 ? n : (n - at2 < chunk ? n - at2 : chunk);
        if (gtls_conn_feed(c, GTLS_EPOCH_HANDSHAKE, fin + at2, k, 1700000000) != GTLS_OK) {
          failures++;
        }
      }
    }
    check(gtls_conn_is_connected(c), "the server accepts the RFC's client Finished");
  } else {
    const unsigned char * a;
    const unsigned char * b;
    size_t an = 0, bn = 0, used = 0;
    unsigned char got[64];
    size_t got_n = 0;
    size_t at;

    ch = get(&v, "client.send-handshake-record.complete-record", &n);
    for (at = 0; at < n; at += chunk == 0 ? n : chunk) {
      size_t k = chunk == 0 ? n : (n - at < chunk ? n - at : chunk);
      if (gtls_conn_stream_feed(c, ch + at, k, 1700000000, &used) != GTLS_OK) {
        failures++;
      }
    }
    a = get(&v, "server.send-handshake-record.complete-record", &an);
    b = get(&v, "server.send-handshake-record@2.complete-record", &bn);
    check(stream_is(c, a, an, b, bn), "the server's records: ServerHello plain, the flight protected, byte for byte");
    ch = get(&v, "client.send-handshake-record@2.complete-record", &n);
    for (at = 0; at < n; at += chunk == 0 ? n : chunk) {
      size_t k = chunk == 0 ? n : (n - at < chunk ? n - at : chunk);
      if (gtls_conn_stream_feed(c, ch + at, k, 1700000000, &used) != GTLS_OK) {
        failures++;
      }
    }
    check(gtls_conn_is_connected(c), "the server accepts the RFC's client Finished record");
    ch = get(&v, "client.send-application-data-record.complete-record", &n);
    check(gtls_conn_stream_feed(c, ch, n, 1700000000, &used) == GTLS_OK &&
        gtls_conn_read(c, got, sizeof got, &got_n) == GTLS_OK &&
        same(&v, "client.send-application-data-record.payload", got, got_n), "the server reads the RFC's data record");
    {
      size_t w = 0;
      const unsigned char * pl = get(&v, "server.send-application-data-record.payload", &n);
      gtls_conn_write(c, NULL, 0, &w);
      c->sec.wr.seq = 1;
      check(gtls_conn_write(c, pl, n, &w) == GTLS_OK, "the server writes");
      a = get(&v, "server.send-application-data-record.complete-record", &an);
      check(stream_is(c, a, an, NULL, 0), "the server's data record is the RFC's");
      gtls_conn_close(c);
      a = get(&v, "server.send-alert-record.complete-record", &an);
      check(stream_is(c, a, an, NULL, 0), "the server's close_notify record is the RFC's");
    }
  }
  gtls_conn_free(c);
  gtls_context_free(ctx);
  gcert_key_free(key);
  free(ed_cert);
  free(ed_key);
}

/* --------------------------------------------------------------- the loopback */

static int carry(GTLS_Conn * from, GTLS_Conn * to, size_t chunk, unsigned char * acc, size_t * acc_len) {
  const unsigned char * p = NULL;
  size_t n = 0, at = 0;
  unsigned char * copy;

  if (gtls_conn_stream_output(from, &p, &n) != GTLS_OK || n == 0) {
    return 0;
  }
  copy = malloc(n);
  memcpy(copy, p, n);
  (void)gtls_conn_stream_consume(from, n);
  while (at < n) {
    size_t k = chunk == 0 ? n - at : (n - at < chunk ? n - at : chunk);
    size_t used = 0;
    unsigned char sink[4096];
    size_t got = 0;

    if (gtls_conn_stream_feed(to, copy + at, k, 1700000000, &used) != GTLS_OK) {
      free(copy);
      return -1;
    }
    at += used;
    while (gtls_conn_read(to, sink, sizeof sink, &got) == GTLS_OK && got != 0) {
      if (acc != NULL && *acc_len + got <= 8192u) {
        memcpy(acc + *acc_len, sink, got);
        *acc_len += got;
      }
    }
    if (used == 0) {
      break;
    }
  }
  free(copy);
  return 1;
}

static void loopback(const char * dir, GTLS_Suite suite, GTLS_Group group, size_t chunk, int retry) {
  size_t leaf_len = 0, ca_len = 0, key_len = 0, i;
  unsigned char * leaf = slurp(dir, "ed-leaf.der", &leaf_len);
  unsigned char * ca = slurp(dir, "ed-ca.der", &ca_len);
  unsigned char * kd = slurp(dir, "ed-leaf.pkcs8", &key_len);
  GCERT_TrustStore * trust = NULL;
  GCERT_Key * key = NULL;
  GTLS_ContextConfig cc, sc;
  GTLS_Identity id;
  GTLS_Context * cctx = NULL;
  GTLS_Context * sctx = NULL;
  GTLS_Conn * c = NULL;
  GTLS_Conn * s = NULL;
  const void * chain[1];
  size_t lens[1];
  static const char * const names[1] = {"ed.example.com"};
  GTLS_Group only_p256 = GTLS_GROUP_SECP256R1;
  unsigned char data[3000];
  size_t w = 0, total = 0;
  static unsigned char back[8192];
  size_t back_len = 0;
  int ok;

  if (leaf == NULL || ca == NULL || kd == NULL) {
    failures++;
    return;
  }
  gcert_trust_new(NULL, NULL, &trust);
  gcert_trust_add_der(trust, ca, ca_len);
  gcert_key_from_pkcs8(NULL, kd, key_len, &key);
  gtls_context_config_default(&cc);
  gtls_context_config_default(&sc);
  cc.trust = trust;
  cc.groups = &group;
  cc.group_count = 1;
  if (retry) {
    static const GTLS_Group both[2] = {GTLS_GROUP_X25519, GTLS_GROUP_SECP256R1};
    cc.groups = both;
    cc.group_count = 2;
    sc.groups = &only_p256;
    sc.group_count = 1;
  }
  sc.role = GTLS_ROLE_SERVER;
  sc.suites = &suite;
  sc.suite_count = 1;
  chain[0] = leaf;
  lens[0] = leaf_len;
  memset(&id, 0, sizeof id);
  id.chain = chain;
  id.chain_lens = lens;
  id.chain_count = 1;
  id.key = key;
  id.names = names;
  id.name_count = 1;
  sc.identities = &id;
  sc.identity_count = 1;
  gtls_context_new(NULL, &cc, &cctx);
  gtls_context_new(NULL, &sc, &sctx);
  gtls_conn_new(cctx, "ed.example.com", 14, &c);
  gtls_conn_new_server(sctx, &s);
  gtls_conn_start(c);
  gtls_conn_start(s);
  for (i = 0; i < 100; i++) {
    int a = carry(c, s, chunk, NULL, NULL);
    int b = carry(s, c, chunk, NULL, NULL);

    if (a < 0 || b < 0 || (a == 0 && b == 0)) {
      break;
    }
  }
  check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "a real client and server complete a handshake");
  check(gtls_conn_suite(c) == suite && gtls_conn_suite(s) == suite, "and agree on the suite");
  check(gtls_conn_retried(c) == retry && gtls_conn_retried(s) == retry, "and on whether there was a retry");
  for (i = 0; i < sizeof data; i++) {
    data[i] = (unsigned char)(i * 7 + 3);
  }
  ok = gtls_conn_write(c, data, sizeof data, &w) == GTLS_OK && w == sizeof data;
  gtls_conn_key_update(c, 1);
  ok = ok && gtls_conn_write(c, data, 100, &w) == GTLS_OK;
  for (i = 0; i < 50; i++) {
    int a = carry(c, s, chunk, back, &back_len);
    int b = carry(s, c, chunk, NULL, NULL);

    if (a == 0 && b == 0) {
      break;
    }
  }
  total = back_len;
  check(ok && total >= sizeof data && memcmp(back, data, sizeof data) == 0, "application data survives, across a key update");
  gtls_conn_close(c);
  for (i = 0; i < 10; i++) {
    carry(c, s, chunk, NULL, NULL);
    carry(s, c, chunk, NULL, NULL);
  }
  check(gtls_conn_peer_closed(s) && gtls_conn_stream_eof(s) == GTLS_OK, "close_notify ends it cleanly");
  gtls_conn_free(c);
  gtls_conn_free(s);
  gtls_context_free(cctx);
  gtls_context_free(sctx);
  gcert_trust_free(trust);
  gcert_key_free(key);
  free(leaf);
  free(ca);
  free(kd);
}

/* ------------------------------------------------------------- resumption */

static void resumption_known_answers(const char * dir) {
  Vec simple, resumed;
  unsigned char psk[GTLS_HASH_MAX], out[GTLS_HASH_MAX], key[GTLS_HASH_MAX], th[GTLS_HASH_MAX];
  GTLS_Schedule s;
  GTLS_MacScratch mac;
  static const unsigned char nonce[2] = {0, 0};
  size_t n;
  const unsigned char * p;

  if (!load(&simple, dir, "simple-1rtt") || !load(&resumed, dir, "resumed")) {
    failures++;
    return;
  }
  memset(&mac, 0, sizeof mac);
  p = get(&simple, "client.derive-secret-tls13-res-master.expanded", &n);
  check(gtls_resumption_psk(GTLS_HASH_SHA256, p, nonce, sizeof nonce, psk) == GTLS_OK &&
      same(&resumed, "client.extract-secret-early.ikm", psk, 32), "resumption: the PSK a ticket stands for");
  check(gtls_schedule_early_psk(&s, GTLS_HASH_SHA256, psk, 32) == GTLS_OK &&
      same(&resumed, "client.extract-secret-early.secret", s.early, 32), "resumption: the early secret from the PSK");
  check(gtls_schedule_binder_key(&s, key) == GTLS_OK && same(&resumed, "client.calculate-psk-binder.prk", key, 32),
      "resumption: the binder key");
  p = get(&resumed, "client.calculate-psk-binder.binder-hash", &n);
  memcpy(th, p, n);
  check(gtls_binder_compute(GTLS_HASH_SHA256, psk, 32, th, out, &mac) == GTLS_OK &&
      same(&resumed, "client.calculate-psk-binder.finished", out, 32), "resumption: the binder");
  check(gtls_binder_check(GTLS_HASH_SHA256, psk, 32, th, out, 32, &mac) == GTLS_OK, "resumption: the binder checks");
  out[31] ^= 1;
  check(gtls_binder_check(GTLS_HASH_SHA256, psk, 32, th, out, 32, &mac) == GTLS_ERR_MISMATCH, "resumption: a changed binder does not");
  p = get(&resumed, "server.derive-secret-tls13-c-hs-traffic.hash", &n);
  memcpy(th, p, n);
  check(gtls_schedule_handshake(&s, get(&resumed, "server.extract-secret-handshake.ikm", &n), 32, th) == GTLS_OK &&
      same(&resumed, "server.extract-secret-handshake.secret", s.handshake, 32) &&
      same(&resumed, "server.derive-secret-tls13-c-hs-traffic.expanded", s.c_hs, 32) &&
      same(&resumed, "server.derive-secret-tls13-s-hs-traffic.expanded", s.s_hs, 32), "resumption: the handshake secrets");
  p = get(&resumed, "server.derive-secret-tls13-c-ap-traffic.hash", &n);
  memcpy(th, p, n);
  check(gtls_schedule_master(&s, th) == GTLS_OK && same(&resumed, "server.extract-secret-master.secret", s.master, 32) &&
      same(&resumed, "server.derive-secret-tls13-c-ap-traffic.expanded", s.c_ap, 32) &&
      same(&resumed, "server.derive-secret-tls13-s-ap-traffic.expanded", s.s_ap, 32), "resumption: the application secrets");
  {
    /* The RFC's NewSessionTicket and its ServerHello, rebuilt. */
    const unsigned char * nst = get(&simple, "server.construct-a-newsessionticket-handshake-message.newsessionticket", &n);
    GTLS_NewSessionTicket t;
    GTLS_Limits lim;
    GTLS_Buf b;
    GTLS_ServerHelloParams sp;
    const unsigned char * sh;
    size_t shn, kxn;
    const unsigned char * kx;

    gtls_limits_default(&lim);
    check(gtls_msg_parse_new_session_ticket(nst + 4, n - 4, &lim, &t) == GTLS_OK, "resumption: the RFC's NewSessionTicket parses");
    gtls_buf_init(&b, NULL, 4096);
    check(gtls_msg_build_new_session_ticket(&t, &b) == GTLS_OK && b.len == n && memcmp(b.data, nst, n) == 0,
        "resumption: and builds back byte for byte");
    gtls_buf_free(&b);
    sh = get(&resumed, "server.construct-a-serverhello-handshake-message.serverhello", &shn);
    kx = get(&resumed, "server.create-an-ephemeral-x25519-key-pair.public-key", &kxn);
    memset(&sp, 0, sizeof sp);
    memcpy(sp.random, sh + 6, 32);
    sp.suite = GTLS_SUITE_AES_128_GCM_SHA256;
    sp.group = GTLS_GROUP_X25519;
    sp.key_exchange = kx;
    sp.key_exchange_len = kxn;
    sp.psk = 1;
    gtls_buf_init(&b, NULL, 4096);
    check(gtls_msg_build_server_hello(&sp, &b) == GTLS_OK && b.len == shn && memcmp(b.data, sh, shn) == 0,
        "resumption: the RFC's ServerHello with its pre_shared_key, byte for byte");
    gtls_buf_free(&b);
  }
  gtls_schedule_wipe(&s);
}

static void early_known_answers(const char * dir) {
  Vec v;
  GTLS_Schedule s;
  GTLS_RecordKeys k;
  unsigned char th[32], key[GTLS_KEY_MAX], iv[GTLS_IV_LEN];
  const unsigned char * hello;
  const unsigned char * ikm;
  size_t hn, n;

  if (!load(&v, dir, "resumed")) {
    failures++;
    return;
  }
  hello = get(&v, "client.send-handshake-record.payload", &hn);
  check(gsec_sha256(hello, hn, th) == GSEC_OK && same(&v, "client.derive-secret-tls13-c-e-traffic.hash", th, 32),
      "early data: the transcript hash is the whole ClientHello");
  ikm = get(&v, "client.extract-secret-early.ikm", &n);
  check(gtls_schedule_early_psk(&s, GTLS_HASH_SHA256, ikm, 32) == GTLS_OK &&
      gtls_schedule_early_traffic(&s, th) == GTLS_OK &&
      same(&v, "client.derive-secret-tls13-c-e-traffic.expanded", s.c_e, 32), "early data: client_early_traffic_secret");
  check(gtls_traffic_keys(GTLS_SUITE_AES_128_GCM_SHA256, s.c_e, key, iv) == GTLS_OK &&
      same(&v, "client.derive-write-traffic-keys-for-early-application-data.key-expanded", key, 16) &&
      same(&v, "client.derive-write-traffic-keys-for-early-application-data.iv-expanded", iv, GTLS_IV_LEN),
      "early data: the key and IV of the early records");
  check(gtls_record_keys_from_secret(&k, GTLS_SUITE_AES_128_GCM_SHA256, s.c_e, 0) == GTLS_OK &&
      seal_expect(&k, &v, "client.send-application-data-record.complete-record",
          "client.send-application-data-record.payload", GTLS_CT_APPLICATION_DATA) &&
      seal_expect(&k, &v, "client.send-handshake-record@2.complete-record", "client.send-handshake-record@2.payload",
          GTLS_CT_HANDSHAKE), "early data: the early record and EndOfEarlyData, sealed, the second under one key");
  check(gtls_record_keys_from_secret(&k, GTLS_SUITE_AES_128_GCM_SHA256, s.c_e, 0) == GTLS_OK &&
      open_expect(&k, &v, "client.send-application-data-record.complete-record",
          "client.send-application-data-record.payload", GTLS_CT_APPLICATION_DATA) &&
      open_expect(&k, &v, "client.send-handshake-record@2.complete-record", "client.send-handshake-record@2.payload",
          GTLS_CT_HANDSHAKE), "early data: and opened in order");
  {
    GTLS_Buf b;
    const unsigned char * eoed = get(&v, "client.construct-an-endofearlydata-handshake-message.endofearlydata", &n);

    gtls_buf_init(&b, NULL, 64);
    check(gtls_msg_build_end_of_early_data(&b) == GTLS_OK && b.len == n && memcmp(b.data, eoed, n) == 0,
        "early data: EndOfEarlyData is the RFC's four bytes");
    gtls_buf_free(&b);
  }
  gtls_schedule_wipe(&s);
}

static int probe_replay(void * user, const unsigned char id[32], int64_t issued, uint32_t age_ms) {
  (void)user;
  (void)id;
  (void)issued;
  (void)age_ms;
  return 1;
}

static void resume_loopback(const char * dir, GTLS_Suite suite, GTLS_Group group, size_t chunk, int retry,
    int early) {
  size_t leaf_len = 0, ca_len = 0, key_len = 0, i, round;
  unsigned char * leaf = slurp(dir, "ed-leaf.der", &leaf_len);
  unsigned char * ca = slurp(dir, "ed-ca.der", &ca_len);
  unsigned char * kd = slurp(dir, "ed-leaf.pkcs8", &key_len);
  GCERT_TrustStore * trust = NULL;
  GCERT_Key * key = NULL;
  GTLS_ContextConfig cc, sc;
  GTLS_Identity id;
  GTLS_Context * cctx = NULL;
  GTLS_Context * sctx = NULL;
  GTLS_Conn * c = NULL;
  GTLS_Conn * s = NULL;
  GTLS_Session * session = NULL;
  GTLS_TicketKey tk;
  const void * chain[1];
  size_t lens[1];
  static const char * const names[1] = {"ed.example.com"};
  GTLS_Group only_p256 = GTLS_GROUP_SECP256R1;
  unsigned char data[2000];
  static unsigned char back[8192];
  size_t back_len = 0, w = 0;
  int resumed_ok = 0;

  if (leaf == NULL || ca == NULL || kd == NULL) {
    failures++;
    return;
  }
  gcert_trust_new(NULL, NULL, &trust);
  gcert_trust_add_der(trust, ca, ca_len);
  gcert_key_from_pkcs8(NULL, kd, key_len, &key);
  gtls_context_config_default(&cc);
  gtls_context_config_default(&sc);
  cc.trust = trust;
  cc.groups = &group;
  cc.group_count = 1;
  if (retry) {
    static const GTLS_Group both[2] = {GTLS_GROUP_X25519, GTLS_GROUP_SECP256R1};
    cc.groups = both;
    cc.group_count = 2;
    sc.groups = &only_p256;
    sc.group_count = 1;
  }
  sc.role = GTLS_ROLE_SERVER;
  sc.suites = &suite;
  sc.suite_count = 1;
  chain[0] = leaf;
  lens[0] = leaf_len;
  memset(&id, 0, sizeof id);
  id.chain = chain;
  id.chain_lens = lens;
  id.chain_count = 1;
  id.key = key;
  id.names = names;
  id.name_count = 1;
  sc.identities = &id;
  sc.identity_count = 1;
  memset(&tk, 0x5a, sizeof tk);
  tk.not_before = 1699990000;
  tk.not_after = 1700100000;
  sc.ticket_keys = &tk;
  sc.ticket_key_count = 1;
  if (early) {
    cc.max_early_data = 1000;
    sc.max_early_data = 1000;
    sc.anti_replay = probe_replay;
  }
  gtls_context_new(NULL, &cc, &cctx);
  gtls_context_new(NULL, &sc, &sctx);
  for (round = 0; round < 2; round++) {
    back_len = 0;
    gtls_conn_new(cctx, "ed.example.com", 14, &c);
    gtls_conn_new_server(sctx, &s);
    if (round == 1) {
      check(gtls_conn_set_session(c, session, 1700000000) == GTLS_OK, "a session is offered");
    }
    gtls_conn_start(c);
    gtls_conn_start(s);
    if (early && round == 1) {
      unsigned char eb[300];

      for (i = 0; i < sizeof eb; i++) {
        eb[i] = (unsigned char)(i * 13 + 5);
      }
      check(gtls_conn_write_early(c, eb, sizeof eb, &w) == GTLS_OK && w == sizeof eb, "early data is written");
    }
    for (i = 0; i < 100; i++) {
      int a = carry(c, s, chunk, NULL, NULL);
      int b = carry(s, c, chunk, NULL, NULL);

      if (a < 0 || b < 0 || (a == 0 && b == 0)) {
        break;
      }
    }
    check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), round == 0 ? "a full handshake with a ticket" : "a resumed handshake");
    if (early && round == 1) {
      unsigned char eb[300], got[400];
      size_t gn = 0, rn = 0;
      GTLS_EarlyStatus cs = GTLS_EARLY_NONE, ss = GTLS_EARLY_NONE;
      GTLS_Result cr = gtls_conn_early_status(c, &cs);

      for (i = 0; i < sizeof eb; i++) {
        eb[i] = (unsigned char)(i * 13 + 5);
      }
      (void)gtls_conn_early_status(s, &ss);
      if (retry) {
        check(cr == GTLS_ERR_EARLY_REJECTED && cs == GTLS_EARLY_REJECTED && ss == GTLS_EARLY_REJECTED,
            "early data after a retry: refused, and the client is told");
        check(gtls_conn_early_resend(c, got, sizeof got, &rn) == GTLS_OK && rn == sizeof eb && memcmp(got, eb, rn) == 0,
            "early data after a retry: handed back");
        check(gtls_conn_read_early(s, got, sizeof got, &gn) == GTLS_OK && gn == 0, "early data after a retry: none delivered");
      } else {
        check(cr == GTLS_OK && cs == GTLS_EARLY_ACCEPTED && ss == GTLS_EARLY_ACCEPTED, "early data: accepted by both");
        check(gtls_conn_read_early(s, got, sizeof got, &gn) == GTLS_OK && gn == sizeof eb && memcmp(got, eb, gn) == 0,
            "early data: delivered through the early read");
        check(gtls_conn_read_early(s, got, sizeof got, &gn) == GTLS_OK && gn == 0, "early data: once");
      }
    }
    check(gtls_conn_resumed(c) == (int)round && gtls_conn_resumed(s) == (int)round, round == 0 ? "is not resumed" : "is resumed on both ends");
    check(gtls_conn_retried(c) == retry, "with or without a retry");
    check(gtls_conn_session_count(c) == 1, "and a ticket arrives");
    if (round == 1) {
      const unsigned char * der = NULL;
      size_t dn = 1;

      check(gtls_conn_peer_certificate(c, &der, &dn) == GTLS_OK && dn == 0, "no certificate in the abbreviated one");
    }
    if (round == 0) {
      check(gtls_conn_session(c, 0, &session) == GTLS_OK, "the client keeps the session");
    }
    for (i = 0; i < sizeof data; i++) {
      data[i] = (unsigned char)(i * 11 + round);
    }
    check(gtls_conn_write(c, data, sizeof data, &w) == GTLS_OK && w == sizeof data, "the client writes");
    for (i = 0; i < 30; i++) {
      int a = carry(c, s, chunk, back, &back_len);
      int b = carry(s, c, chunk, NULL, NULL);

      if (a == 0 && b == 0) {
        break;
      }
    }
    check(back_len == sizeof data && memcmp(back, data, sizeof data) == 0, "application data arrives");
    resumed_ok += gtls_conn_resumed(c);
    gtls_conn_free(c);
    gtls_conn_free(s);
    c = NULL;
    s = NULL;
  }
  check(resumed_ok == 1, "only the second connection was resumed");
  gtls_session_free(session);
  gtls_context_free(cctx);
  gtls_context_free(sctx);
  gcert_trust_free(trust);
  gcert_key_free(key);
  free(leaf);
  free(ca);
  free(kd);
}

/* ------------------------------------------------------------------ TLS 1.2 */

/*
 * The recorded TLS 1.2 handshakes in tests/data/trace12 (an OpenSSL client and
 * server, the keylog's master secret, and both directions' bytes): the keys
 * the master secret and the hellos' randoms give, every protected record
 * opened, each plaintext sealed again into the recorded bytes, and both
 * Finished messages computed.
 */

#define REC12_MAX 16

typedef struct {
  const unsigned char * header;
  const unsigned char * body;
  size_t len;
} Rec12;

typedef struct {
  uint32_t suite;
  unsigned char random[32];
  unsigned char master[48];
  int keylog;
  unsigned char * dir[2];   /* c2s, s2c */
  size_t dir_len[2];
  unsigned char * app[2];
  size_t app_len[2];
} Trace12;

static unsigned char * unhex(const char * s, size_t * n) {
  size_t len = 0, i;
  unsigned char * out;

  while (hexval(s[len]) >= 0) {
    len++;
  }
  out = malloc(len / 2 + 1);
  if (out == NULL) {
    *n = 0;
    return NULL;
  }
  for (i = 0; i + 1 < len; i += 2) {
    out[i / 2] = (unsigned char)(hexval(s[i]) * 16 + hexval(s[i + 1]));
  }
  *n = len / 2;
  return out;
}

static int load_trace12(const char * dir, const char * code, Trace12 * t) {
  char path[1024];
  char * line = NULL;
  size_t cap = 0;
  FILE * f;
  int dup = 0;

  memset(t, 0, sizeof *t);
  snprintf(path, sizeof path, "%s/../trace12/%s.trace", dir, code);
  f = fopen(path, "r");
  if (f == NULL) {
    fprintf(stderr, "cannot open %s\n", path);
    return 0;
  }
  while (getline(&line, &cap, f) > 0) {
    size_t n = 0;
    unsigned char * b;
    unsigned char ** slot = NULL;
    size_t * slot_len = NULL;
    size_t skip = 0;

    if (strncmp(line, "c2s ", 4) == 0) {
      slot = &t->dir[0], slot_len = &t->dir_len[0], skip = 4;
    } else if (strncmp(line, "s2c ", 4) == 0) {
      slot = &t->dir[1], slot_len = &t->dir_len[1], skip = 4;
    } else if (strncmp(line, "app.c2s ", 8) == 0) {
      slot = &t->app[0], slot_len = &t->app_len[0], skip = 8;
    } else if (strncmp(line, "app.s2c ", 8) == 0) {
      slot = &t->app[1], slot_len = &t->app_len[1], skip = 8;
    }
    if (slot != NULL) {
      if (*slot != NULL) {
        dup = 1; /* a line given twice: the trace is not one connection's */
      } else {
        *slot = unhex(line + skip, slot_len);
      }
      continue;
    }
    if (strncmp(line, "suite ", 6) == 0) {
      t->suite = (uint32_t)strtoul(line + 6, NULL, 16);
    } else if (strncmp(line, "keylog CLIENT_RANDOM ", 21) == 0) {
      b = unhex(line + 21, &n);
      if (n == 32 && line[21 + 64] == ' ') {
        memcpy(t->random, b, 32);
        free(b);
        b = unhex(line + 21 + 65, &n);
        if (n == 48) {
          memcpy(t->master, b, 48);
          t->keylog = 1;
        }
      }
      free(b);
    }
  }
  free(line);
  fclose(f);
  return !dup && t->suite != 0 && t->keylog && t->dir[0] != NULL && t->dir[1] != NULL && t->app[0] != NULL &&
      t->app[1] != NULL;
}

static void free_trace12(Trace12 * t) {
  free(t->dir[0]);
  free(t->dir[1]);
  free(t->app[0]);
  free(t->app[1]);
}

/* The records of one direction; 0 if it does not split into whole records. */
static size_t split12(const unsigned char * p, size_t n, Rec12 * out) {
  size_t at = 0, k = 0;

  while (at < n) {
    size_t len;

    if (n - at < 5 || k == REC12_MAX) {
      return 0;
    }
    len = (size_t)p[at + 3] << 8 | p[at + 4];
    if (n - at - 5 < len) {
      return 0;
    }
    out[k].header = p + at;
    out[k].body = p + at + 5;
    out[k].len = len;
    k++;
    at += 5 + len;
  }
  return k;
}

/* The handshake messages before ChangeCipherSpec, into @p hs; their offsets
 * into @p off and @p mlen; the index of the first protected record in *first.
 * 0 if they do not fit in @p hs_cap bytes or do not split into messages. */
static size_t messages12(const Rec12 * r, size_t nr, unsigned char * hs, size_t hs_cap, size_t * off,
    size_t * mlen, size_t * first) {
  size_t i, len = 0, at = 0, k = 0;

  for (i = 0; i < nr && r[i].header[0] == 22; i++) {
    if (r[i].len > hs_cap - len) {
      return 0; /* more handshake bytes than the trace's messages can be */
    }
    memcpy(hs + len, r[i].body, r[i].len);
    len += r[i].len;
  }
  *first = i < nr && r[i].header[0] == 20 ? i + 1 : nr + 1;
  while (at + 4 <= len && k < 8) {
    size_t m = 4 + ((size_t)hs[at + 1] << 16 | (size_t)hs[at + 2] << 8 | hs[at + 3]);

    if (len - at < m) {
      return 0;
    }
    off[k] = at;
    mlen[k] = m;
    k++;
    at += m;
  }
  return at == len ? k : 0;
}

/* The reference record body of RFC 5246 section 6.2.3.3, through security's
 * AEADs directly: AES-GCM's nonce is the 4-byte salt and @p explicit8, which
 * goes in front of the ciphertext; ChaCha20-Poly1305's is the IV XORed with
 * the sequence number. */
static size_t ref_seal12(const GTLS_Tls12Keys * keys, int client, uint64_t seq, unsigned type,
    const unsigned char * pt, size_t pt_len, const unsigned char * explicit8, unsigned char * body) {
  const unsigned char * key = client ? keys->client_key : keys->server_key;
  const unsigned char * iv = client ? keys->client_iv : keys->server_iv;
  int gcm = keys->iv_len == 4;
  size_t ex = gcm ? 8 : 0, i;
  unsigned char nonce[12], aad[13];
  GSEC_Result g;

  for (i = 0; i < 8; i++) {
    aad[i] = (unsigned char)(seq >> (56u - 8u * i));
  }
  aad[8] = (unsigned char)type;
  aad[9] = 3;
  aad[10] = 3;
  aad[11] = (unsigned char)(pt_len >> 8);
  aad[12] = (unsigned char)pt_len;
  if (gcm) {
    memcpy(nonce, iv, 4);
    memcpy(nonce + 4, explicit8, 8);
    memcpy(body, explicit8, 8);
    g = gsec_aes_gcm_encrypt(key, keys->key_len, nonce, 12, aad, 13, pt, pt_len, body + ex,
        body + ex + pt_len, 16);
  } else {
    memcpy(nonce, iv, 12);
    for (i = 0; i < 8; i++) {
      nonce[4 + i] ^= aad[i];
    }
    g = gsec_chacha20_poly1305_encrypt(key, nonce, aad, 13, pt, pt_len, body, body + pt_len);
  }
  return g == GSEC_OK ? ex + pt_len + 16 : 0;
}

static void trace12(const char * dir, const char * code, GTLS_Hash hash, size_t key_len, size_t iv_len) {
  Trace12 t;
  Rec12 rec[2][REC12_MAX];
  size_t nr[2], nm[2], first[2], off[2][8], mlen[2][8], d, i;
  static unsigned char hs[2][8192];
  static unsigned char pt[2][REC12_MAX][GTLS_RECORD_PLAIN_MAX];
  size_t pt_len[2][REC12_MAX], np[2] = {0, 0};
  unsigned type[2][REC12_MAX];
  GTLS_Tls12Keys keys, swapped;
  unsigned char kb[2 * GTLS_KEY_MAX + 2 * GTLS_IV_LEN], split[sizeof kb];
  const unsigned char * cr;
  const unsigned char * sr;
  int opened = 1, resealed = 1, same_as_ref = 1, refused = 0;

  if (!load_trace12(dir, code, &t)) {
    check(0, "a recorded TLS 1.2 handshake loads");
    free_trace12(&t);
    return;
  }
  for (d = 0; d < 2; d++) {
    nr[d] = split12(t.dir[d], t.dir_len[d], rec[d]);
    nm[d] = messages12(rec[d], nr[d], hs[d], sizeof hs[d], off[d], mlen[d], &first[d]);
  }
  check(nr[0] > 0 && nr[1] > 0, "both directions split into whole records");
  check(nm[0] == 2 && hs[0][off[0][0]] == 1 && hs[0][off[0][1]] == 16,
      "the client sent ClientHello and ClientKeyExchange before ChangeCipherSpec");
  check(nm[1] == 4 && hs[1][off[1][0]] == 2 && hs[1][off[1][3]] == 14,
      "the server sent ServerHello to ServerHelloDone before ChangeCipherSpec");
  if (nm[0] != 2 || nm[1] != 4 || first[0] > nr[0] || first[1] > nr[1]) {
    free_trace12(&t);
    return;
  }
  cr = hs[0] + off[0][0] + 6;
  sr = hs[1] + off[1][0] + 6;
  check(memcmp(cr, t.random, 32) == 0, "the keylog names this connection");
  check(gtls_tls12_traffic_keys(t.suite, t.master, cr, sr, &keys) == GTLS_OK && keys.key_len == key_len &&
          keys.iv_len == iv_len, "the suite's keys from the master secret and the randoms");
  check(gtls_tls12_key_block(hash, t.master, cr, sr, kb, 2 * key_len + 2 * iv_len) == GTLS_OK, "the key block");
  memcpy(split, keys.client_key, key_len);
  memcpy(split + key_len, keys.server_key, key_len);
  memcpy(split + 2 * key_len, keys.client_iv, iv_len);
  memcpy(split + 2 * key_len + iv_len, keys.server_iv, iv_len);
  check(memcmp(split, kb, 2 * key_len + 2 * iv_len) == 0, "is split client key, server key, client IV, server IV");

  for (d = 0; d < 2; d++) {
    GTLS_RecordKeys open_k, seal_k;

    memset(&open_k, 0, sizeof open_k);
    memset(&seal_k, 0, sizeof seal_k);
    if (gtls_record12_keys_install(&open_k, t.suite, &keys, d == 0, 0) != GTLS_OK ||
        gtls_record12_keys_install(&seal_k, t.suite, &keys, d == 0, 0) != GTLS_OK) {
      opened = 0;
      break;
    }
    for (i = first[d]; i < nr[d]; i++) {
      size_t k = np[d], n = 0;
      uint64_t seq = (uint64_t)k;
      static unsigned char ref[GTLS_RECORD_PLAIN_MAX + 64];
      unsigned char be[8];
      size_t j, rn;
      GTLS_Buf b;

      if (gtls_record12_open(&open_k, rec[d][i].header, rec[d][i].body, rec[d][i].len, pt[d][k], &n) != GTLS_OK) {
        opened = 0;
        break;
      }
      pt_len[d][k] = n;
      type[d][k] = rec[d][i].header[0];
      np[d]++;
      /* The recorded record, from its plaintext and its own explicit part. */
      rn = ref_seal12(&keys, d == 0, seq, type[d][k], pt[d][k], n, rec[d][i].body, ref);
      if (rn != rec[d][i].len || memcmp(ref, rec[d][i].body, rn) != 0) {
        resealed = 0;
      }
      /* This library's record: the reference's with the sequence number as
       * the explicit part, which for ChaCha20-Poly1305 is the recorded one. */
      for (j = 0; j < 8; j++) {
        be[j] = (unsigned char)(seq >> (56u - 8u * j));
      }
      rn = ref_seal12(&keys, d == 0, seq, type[d][k], pt[d][k], n, be, ref);
      gtls_buf_init(&b, NULL, 1u << 16);
      if (gtls_record12_seal(&seal_k, type[d][k], pt[d][k], n, &b) != GTLS_OK || b.len != 5 + rn ||
          memcmp(b.data, rec[d][i].header, 3) != 0 || memcmp(b.data + 5, ref, rn) != 0 ||
          (iv_len == 12 && memcmp(b.data, rec[d][i].header, 5 + rec[d][i].len) != 0)) {
        same_as_ref = 0;
      }
      gtls_buf_free(&b);
    }
  }
  check(opened && np[0] >= 3 && np[1] >= 2, "every protected record opens, both directions");
  check(resealed, "each plaintext sealed again with its explicit part is the recorded record, byte for byte");
  check(same_as_ref, "and this library seals it with the sequence number as the explicit part");
  if (np[0] < 3 || np[1] < 2) {
    free_trace12(&t);
    return;
  }
  check(type[0][1] == 23 && pt_len[0][1] == t.app_len[0] && memcmp(pt[0][1], t.app[0], t.app_len[0]) == 0,
      "the client's line");
  check(type[1][1] == 23 && pt_len[1][1] == t.app_len[1] && memcmp(pt[1][1], t.app[1], t.app_len[1]) == 0,
      "the server's line");
  check(type[0][2] == 21 && pt_len[0][2] == 2 && pt[0][2][0] == 1 && pt[0][2][1] == 0, "the client's close_notify");

  {
    static const unsigned char fin_hdr[4] = {20, 0, 0, 12};
    GTLS_Transcript tr;
    GTLS_Prf12Scratch w;
    unsigned char th[GTLS_HASH_MAX], vd[GTLS_TLS12_VERIFY_LEN];
    int ok;

    memset(&w, 0, sizeof w);
    check(type[0][0] == 22 && pt_len[0][0] == 16 && memcmp(pt[0][0], fin_hdr, 4) == 0, "the client's Finished");
    check(type[1][0] == 22 && pt_len[1][0] == 16 && memcmp(pt[1][0], fin_hdr, 4) == 0, "the server's Finished");
    ok = gtls_transcript_init(&tr) == GTLS_OK &&
        gtls_transcript_update(&tr, hs[0] + off[0][0], mlen[0][0]) == GTLS_OK;
    for (i = 0; i < 4; i++) {
      ok = ok && gtls_transcript_update(&tr, hs[1] + off[1][i], mlen[1][i]) == GTLS_OK;
    }
    ok = ok && gtls_transcript_select(&tr, hash) == GTLS_OK &&
        gtls_transcript_update(&tr, hs[0] + off[0][1], mlen[0][1]) == GTLS_OK &&
        gtls_transcript_snapshot(&tr, hash, th) == GTLS_OK &&
        gtls_tls12_finished_verify_data(hash, t.master, 1, th, vd, &w) == GTLS_OK;
    check(ok && memcmp(vd, pt[0][0] + 4, 12) == 0, "the client's Finished is PRF(master, \"client finished\", hash)");
    check(gtls_tls12_finished_check(hash, t.master, 0, th, pt[0][0] + 4, 12, &w) == GTLS_ERR_FINISHED,
        "and is not the server's");
    ok = gtls_transcript_update(&tr, pt[0][0], 16) == GTLS_OK && gtls_transcript_snapshot(&tr, hash, th) == GTLS_OK &&
        gtls_tls12_finished_verify_data(hash, t.master, 0, th, vd, &w) == GTLS_OK;
    check(ok && memcmp(vd, pt[1][0] + 4, 12) == 0, "the server's Finished is PRF(master, \"server finished\", hash)");
    gtls_transcript_wipe(&tr);
  }

  /* The control: the randoms swapped give keys that open nothing. It holds
   * only if those keys were made and the open was tried and refused. */
  if (gtls_tls12_traffic_keys(t.suite, t.master, sr, cr, &swapped) == GTLS_OK) {
    GTLS_RecordKeys k;
    size_t n = 0;

    memset(&k, 0, sizeof k);
    refused = gtls_record12_keys_install(&k, t.suite, &swapped, 1, 0) == GTLS_OK &&
        gtls_record12_open(&k, rec[0][first[0]].header, rec[0][first[0]].body, rec[0][first[0]].len, pt[0][0],
            &n) == GTLS_ERR_MISMATCH;
  }
  check(refused, "the randoms swapped give keys that open nothing (the control)");
  free_trace12(&t);
}

/* A real TLS 1.2 client and server: a full handshake that sends a ticket,
 * data both ways, close_notify; then the same resumed from the ticket. */
static void loopback12(const char * dir, GTLS_Tls12Suite suite, const char * cred, const char * host, GTLS_Group group,
    size_t chunk) {
  char name[64];
  size_t leaf_len = 0, ca_len = 0, key_len = 0, i, round;
  unsigned char * leaf;
  unsigned char * ca;
  unsigned char * kd;
  GCERT_TrustStore * trust = NULL;
  GCERT_Key * key = NULL;
  GTLS_ContextConfig cc, sc;
  GTLS_Identity id;
  GTLS_Context * cctx = NULL;
  GTLS_Context * sctx = NULL;
  GTLS_Session * session = NULL;
  GTLS_TicketKey tk;
  const void * chain[1];
  size_t lens[1];
  const char * names[1];
  unsigned char data[2500];
  static unsigned char back[8192];
  int made;

  snprintf(name, sizeof name, "%s-leaf.der", cred);
  leaf = slurp(dir, name, &leaf_len);
  snprintf(name, sizeof name, "%s-ca.der", cred);
  ca = slurp(dir, name, &ca_len);
  snprintf(name, sizeof name, "%s-leaf.pkcs8", cred);
  kd = slurp(dir, name, &key_len);
  if (leaf == NULL || ca == NULL || kd == NULL) {
    failures++;
    return;
  }
  names[0] = host;
  made = gcert_trust_new(NULL, NULL, &trust) == GCERT_OK && gcert_trust_add_der(trust, ca, ca_len) == GCERT_OK &&
      gcert_key_from_pkcs8(NULL, kd, key_len, &key) == GCERT_OK;
  check(made, "the TLS 1.2 trust store and server key");
  if (!made) {
    gcert_trust_free(trust);
    gcert_key_free(key);
    free(leaf);
    free(ca);
    free(kd);
    return;
  }
  gtls_context_config_default(&cc);
  gtls_context_config_default(&sc);
  cc.versions = GTLS_VERSION_TLS12;
  sc.versions = GTLS_VERSION_TLS12;
  cc.tls12_suites = &suite;
  cc.tls12_suite_count = 1;
  sc.tls12_suites = &suite;
  sc.tls12_suite_count = 1;
  cc.trust = trust;
  sc.role = GTLS_ROLE_SERVER;
  sc.groups = &group;
  sc.group_count = 1;
  chain[0] = leaf;
  lens[0] = leaf_len;
  memset(&id, 0, sizeof id);
  id.chain = chain;
  id.chain_lens = lens;
  id.chain_count = 1;
  id.key = key;
  id.names = names;
  id.name_count = 1;
  sc.identities = &id;
  sc.identity_count = 1;
  memset(&tk, 0x6b, sizeof tk);
  tk.not_before = 1699990000;
  tk.not_after = 1700100000;
  sc.ticket_keys = &tk;
  sc.ticket_key_count = 1;
  check(gtls_context_new(NULL, &cc, &cctx) == GTLS_OK && gtls_context_new(NULL, &sc, &sctx) == GTLS_OK,
      "TLS 1.2 contexts");
  for (round = 0; round < 2 && cctx != NULL && sctx != NULL; round++) {
    GTLS_Conn * c = NULL;
    GTLS_Conn * s = NULL;
    size_t back_len = 0, w = 0;
    int ok;

    ok = gtls_conn_new(cctx, host, strlen(host), &c) == GTLS_OK && gtls_conn_new_server(sctx, &s) == GTLS_OK;
    check(ok, "TLS 1.2 connections");
    if (!ok) {
      gtls_conn_free(c);
      gtls_conn_free(s);
      break;
    }
    if (round == 1) {
      check(gtls_conn_set_session(c, session, 1700000000) == GTLS_OK, "the TLS 1.2 session is offered");
    }
    check(gtls_conn_start(c) == GTLS_OK && gtls_conn_start(s) == GTLS_OK, "both TLS 1.2 ends start");
    for (i = 0; i < 200; i++) {
      int a = carry(c, s, chunk, NULL, NULL);
      int b = carry(s, c, chunk, NULL, NULL);

      if (a < 0 || b < 0 || (a == 0 && b == 0)) {
        break;
      }
    }
    check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s),
        round == 0 ? "a TLS 1.2 handshake with a ticket" : "a resumed TLS 1.2 handshake");
    check(gtls_conn_version(c) == 0x0303 && gtls_conn_version(s) == 0x0303, "both ends say TLS 1.2");
    check(gtls_conn_suite(c) == (uint16_t)suite && gtls_conn_suite(s) == (uint16_t)suite, "and agree on the suite");
    check(gtls_conn_resumed(c) == (int)round && gtls_conn_resumed(s) == (int)round,
        round == 0 ? "is not resumed" : "is resumed on both ends");
    if (round == 0) {
      check(gtls_conn_session_count(c) == 1 && gtls_conn_session(c, 0, &session) == GTLS_OK,
          "the client keeps the ticket's session");
    } else {
      const unsigned char * der = NULL;
      size_t dn = 1;

      check(gtls_conn_peer_certificate(c, &der, &dn) == GTLS_OK && dn == 0, "no certificate in the abbreviated one");
    }
    for (i = 0; i < sizeof data; i++) {
      data[i] = (unsigned char)(i * 5 + 17 * round + (unsigned)suite);
    }
    ok = gtls_conn_write(c, data, sizeof data, &w) == GTLS_OK && w == sizeof data;
    for (i = 0; i < 40; i++) {
      int a = carry(c, s, chunk, back, &back_len);
      int b = carry(s, c, chunk, NULL, NULL);

      if (a == 0 && b == 0) {
        break;
      }
    }
    check(ok && back_len == sizeof data && memcmp(back, data, sizeof data) == 0, "the client's data arrives");
    back_len = 0;
    for (i = 0; i < sizeof data; i++) {
      data[i] = (unsigned char)(i * 3 + 101 + round);
    }
    ok = gtls_conn_write(s, data, sizeof data, &w) == GTLS_OK && w == sizeof data;
    for (i = 0; i < 40; i++) {
      int a = carry(s, c, chunk, back, &back_len);
      int b = carry(c, s, chunk, NULL, NULL);

      if (a == 0 && b == 0) {
        break;
      }
    }
    check(ok && back_len == sizeof data && memcmp(back, data, sizeof data) == 0, "the server's data arrives");
    gtls_conn_close(c);
    for (i = 0; i < 10; i++) {
      carry(c, s, chunk, NULL, NULL);
      carry(s, c, chunk, NULL, NULL);
    }
    check(gtls_conn_peer_closed(s) && gtls_conn_stream_eof(s) == GTLS_OK, "close_notify ends it cleanly");
    gtls_conn_free(c);
    gtls_conn_free(s);
  }
  gtls_session_free(session);
  gtls_context_free(cctx);
  gtls_context_free(sctx);
  gcert_trust_free(trust);
  gcert_key_free(key);
  free(leaf);
  free(ca);
  free(kd);
}

/* ---------------------------------------------------- client authentication */

/*
 * A server that asks for the client's certificate, in both versions, over the
 * record stream: an authenticated handshake, a client that declines under
 * REQUEST and one refused under REQUIRE for sending none, a resumption of a
 * ticket that carries the client's identity, and (TLS 1.3) a request after
 * the handshake and a KeyUpdate. The client's CertificateVerify is checked a
 * second time by the probe itself, over the transcript it rebuilds from what
 * went over the wire (TLS 1.3 through the message interface, TLS 1.2 from the
 * plaintext handshake records), so that a defect both ends share, such as the
 * wrong context string or the wrong bytes on both sides, cannot pass. Only
 * verdicts and the peer leaf's digest are printed: an ECDSA signature need not
 * be the same twice.
 */

#define MTLS_LOG 32768u

typedef struct {
  unsigned char * sleaf;
  unsigned char * sca;
  unsigned char * skd;
  unsigned char * cleaf;
  unsigned char * cca;
  unsigned char * ckd;
  size_t sleaf_len, sca_len, skd_len, cleaf_len, cca_len, ckd_len;
  GCERT_TrustStore * ctrust;   /* the client's: the server's CA */
  GCERT_TrustStore * strust;   /* the server's: the client CA */
  GCERT_Key * skey;
  GCERT_Key * ckey;
  const void * schain[1];
  size_t slens[1];
  const void * cchain[1];
  size_t clens[1];
  const char * names[1];
  GTLS_Identity sid, cid;
  GTLS_TicketKey tk;
  GTLS_Suite suite;
  GTLS_Tls12Suite suite12;
  GTLS_Group group;
  GTLS_ContextConfig cc, sc;
  GTLS_Context * cctx;
  GTLS_Context * sctx;
  const char * host;
} Mtls;

static void mtls_free(Mtls * m) {
  gtls_context_free(m->cctx);
  gtls_context_free(m->sctx);
  gcert_trust_free(m->ctrust);
  gcert_trust_free(m->strust);
  gcert_key_free(m->skey);
  gcert_key_free(m->ckey);
  free(m->sleaf);
  free(m->sca);
  free(m->skd);
  free(m->cleaf);
  free(m->cca);
  free(m->ckd);
  memset(m, 0, sizeof *m);
}

/*
 * The server (TLS 1.3: the Ed25519 one; TLS 1.2: the P-256 one, under
 * ECDHE-ECDSA with AES-128-GCM) asking in @p mode and trusting the client CA,
 * and a client holding the P-256 client identity when @p with_id. @p tickets
 * gives the server a ticket key; @p pha turns on post-handshake
 * authentication at both ends.
 */
static int mtls_init(Mtls * m, const char * dir, int v12, GTLS_ClientAuthMode mode, int with_id, int tickets,
    int pha) {
  int made;

  memset(m, 0, sizeof *m);
  m->sleaf = slurp(dir, v12 ? "p256-leaf.der" : "ed-leaf.der", &m->sleaf_len);
  m->sca = slurp(dir, v12 ? "p256-ca.der" : "ed-ca.der", &m->sca_len);
  m->skd = slurp(dir, v12 ? "p256-leaf.pkcs8" : "ed-leaf.pkcs8", &m->skd_len);
  m->cleaf = slurp(dir, "client-leaf.der", &m->cleaf_len);
  m->cca = slurp(dir, "client-ca.der", &m->cca_len);
  m->ckd = slurp(dir, "client-leaf.pkcs8", &m->ckd_len);
  if (m->sleaf == NULL || m->sca == NULL || m->skd == NULL || m->cleaf == NULL || m->cca == NULL || m->ckd == NULL) {
    mtls_free(m);
    failures++;
    return 0;
  }
  m->host = v12 ? "www.example.com" : "ed.example.com";
  made = gcert_trust_new(NULL, NULL, &m->ctrust) == GCERT_OK &&
      gcert_trust_add_der(m->ctrust, m->sca, m->sca_len) == GCERT_OK &&
      gcert_trust_new(NULL, NULL, &m->strust) == GCERT_OK &&
      gcert_trust_add_der(m->strust, m->cca, m->cca_len) == GCERT_OK &&
      gcert_key_from_pkcs8(NULL, m->skd, m->skd_len, &m->skey) == GCERT_OK &&
      gcert_key_from_pkcs8(NULL, m->ckd, m->ckd_len, &m->ckey) == GCERT_OK;
  gtls_context_config_default(&m->cc);
  gtls_context_config_default(&m->sc);
  m->group = GTLS_GROUP_X25519;
  m->cc.trust = m->ctrust;
  m->sc.role = GTLS_ROLE_SERVER;
  m->sc.trust = m->strust;
  m->sc.client_auth = mode;
  m->sc.groups = &m->group;
  m->sc.group_count = 1;
  if (v12) {
    m->suite12 = GTLS_TLS12_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256;
    m->cc.versions = GTLS_VERSION_TLS12;
    m->sc.versions = GTLS_VERSION_TLS12;
    m->cc.tls12_suites = &m->suite12;
    m->cc.tls12_suite_count = 1;
    m->sc.tls12_suites = &m->suite12;
    m->sc.tls12_suite_count = 1;
  } else {
    /* Under TLS 1.2 the client's groups also name the curves its server's
     * ECDSA certificate may be on (RFC 8422 section 5.1), so it keeps its
     * defaults there. */
    m->cc.groups = &m->group;
    m->cc.group_count = 1;
    m->suite = GTLS_SUITE_AES_128_GCM_SHA256;
    m->sc.suites = &m->suite;
    m->sc.suite_count = 1;
  }
  m->schain[0] = m->sleaf;
  m->slens[0] = m->sleaf_len;
  m->names[0] = m->host;
  m->sid.chain = m->schain;
  m->sid.chain_lens = m->slens;
  m->sid.chain_count = 1;
  m->sid.key = m->skey;
  m->sid.names = m->names;
  m->sid.name_count = 1;
  m->sc.identities = &m->sid;
  m->sc.identity_count = 1;
  if (with_id) {
    m->cchain[0] = m->cleaf;
    m->clens[0] = m->cleaf_len;
    m->cid.chain = m->cchain;
    m->cid.chain_lens = m->clens;
    m->cid.chain_count = 1;
    m->cid.key = m->ckey;
    m->cc.identities = &m->cid;
    m->cc.identity_count = 1;
  }
  if (tickets) {
    memset(&m->tk, 0x7c, sizeof m->tk);
    m->tk.not_before = 1699990000;
    m->tk.not_after = 1700100000;
    m->sc.ticket_keys = &m->tk;
    m->sc.ticket_key_count = 1;
  } else {
    m->sc.ticket_count = 0;
  }
  if (pha) {
    m->cc.post_handshake_auth = 1;
    m->sc.post_handshake_auth = 1;
  }
  made = made && gtls_context_new(NULL, &m->cc, &m->cctx) == GTLS_OK && gtls_context_new(NULL, &m->sc, &m->sctx) == GTLS_OK;
  check(made, "client-authentication contexts");
  if (!made) {
    mtls_free(m);
  }
  return made;
}

/** carry(), keeping a copy of what @p from sent in @p log. */
static int carry_log(GTLS_Conn * from, GTLS_Conn * to, size_t chunk, unsigned char * log, size_t * log_len) {
  const unsigned char * p = NULL;
  size_t n = 0;

  if (log != NULL && gtls_conn_stream_output(from, &p, &n) == GTLS_OK && n != 0) {
    if (*log_len + n <= MTLS_LOG) {
      memcpy(log + *log_len, p, n);
      *log_len += n;
    } else {
      *log_len = MTLS_LOG + 1u;   /* too long: the independent check fails */
    }
  }
  return carry(from, to, chunk, NULL, NULL);
}

/** New connections from @p m's contexts, @p session offered if not NULL, carried until quiet. */
static int mtls_connect(Mtls * m, GTLS_Conn ** c, GTLS_Conn ** s, const GTLS_Session * session, size_t chunk,
    unsigned char * clog, size_t * clog_len, unsigned char * slog, size_t * slog_len) {
  size_t i;

  *c = NULL;
  *s = NULL;
  if (gtls_conn_new(m->cctx, m->host, strlen(m->host), c) != GTLS_OK || gtls_conn_new_server(m->sctx, s) != GTLS_OK) {
    return 0;
  }
  if (session != NULL && gtls_conn_set_session(*c, session, 1700000000) != GTLS_OK) {
    return 0;
  }
  if (gtls_conn_start(*c) != GTLS_OK || gtls_conn_start(*s) != GTLS_OK) {
    return 0;
  }
  for (i = 0; i < 200; i++) {
    int a = carry_log(*c, *s, chunk, clog, clog_len);
    int b = carry_log(*s, *c, chunk, slog, slog_len);

    if (a < 0 || b < 0 || (a == 0 && b == 0)) {
      break;
    }
  }
  return 1;
}

static const char * cauth_name(GTLS_ClientAuthStatus st) {
  switch (st) {
    case GTLS_CLIENT_AUTH_NOT_REQUESTED: return "not-requested";
    case GTLS_CLIENT_AUTH_DECLINED: return "declined";
    case GTLS_CLIENT_AUTH_DECLINED_NONE_CONFIGURED: return "declined-none-configured";
    case GTLS_CLIENT_AUTH_DECLINED_NONE_FITTED: return "declined-none-fitted";
    case GTLS_CLIENT_AUTH_DECLINED_BY_CALLBACK: return "declined-by-callback";
    case GTLS_CLIENT_AUTH_AUTHENTICATED: return "authenticated";
    case GTLS_CLIENT_AUTH_REFUSED: return "refused";
    case GTLS_CLIENT_AUTH_PENDING: return "pending";
  }
  return "?";
}

/** Prints what @p conn reports and checks it is @p want. */
static void cauth_is(const GTLS_Conn * conn, const char * who, GTLS_ClientAuthStatus want, const char * what) {
  GTLS_ClientAuthStatus st = GTLS_CLIENT_AUTH_PENDING;
  size_t id = 99;
  GTLS_Result r = gtls_conn_client_auth(conn, &st, &id);
  char line[200];

  if (r == GTLS_OK && st == GTLS_CLIENT_AUTH_AUTHENTICATED && strcmp(who, "client") == 0) {
    printf("info %s: client_auth %s, identity %zu\n", who, cauth_name(st), id);
  } else {
    printf("info %s: client_auth %s (result %d)\n", who, r == GTLS_OK ? cauth_name(st) : "-", (int)r);
  }
  snprintf(line, sizeof line, "%s: %s", what, cauth_name(want));
  check(r == GTLS_OK && st == want && (st != GTLS_CLIENT_AUTH_AUTHENTICATED || strcmp(who, "client") != 0 || id == 0),
      line);
}

/** Prints the digest of the server's view of the client's leaf and checks it is @p m's (or that there is none). */
static void peer_leaf_is(const Mtls * m, const GTLS_Conn * s, int present, const char * what) {
  const unsigned char * der = NULL;
  size_t n = 1, i;
  unsigned char d[32];
  GTLS_Result r = gtls_conn_peer_certificate(s, &der, &n);

  if (r == GTLS_OK && n != 0 && gsec_sha256(der, n, d) == GSEC_OK) {
    printf("info server: peer leaf %zu bytes, sha256 ", n);
    for (i = 0; i < sizeof d; i++) {
      printf("%02x", d[i]);
    }
    printf("\n");
  } else {
    printf("info server: peer leaf none (result %d)\n", (int)r);
  }
  check(r == GTLS_OK && (present ? n == m->cleaf_len && memcmp(der, m->cleaf, n) == 0 : n == 0), what);
}

/** When a connection that should have completed did not, what each end says. */
static void why(const GTLS_Conn * c, const GTLS_Conn * s) {
  if (!gtls_conn_is_connected(c) || !gtls_conn_is_connected(s)) {
    printf("info not connected: client failure %d alert %u peer alert %u; server failure %d alert %u peer alert %u\n",
        (int)gtls_conn_failure(c), gtls_conn_alert(c), gtls_conn_peer_alert(c), (int)gtls_conn_failure(s),
        gtls_conn_alert(s), gtls_conn_peer_alert(s));
  }
}

/** Client data to the server and back, after whatever happened. */
static int mtls_data(GTLS_Conn * c, GTLS_Conn * s, size_t chunk, unsigned seed) {
  unsigned char data[1500];
  static unsigned char back[8192];
  size_t back_len = 0, w = 0, i;
  int ok;

  for (i = 0; i < sizeof data; i++) {
    data[i] = (unsigned char)(i * 9 + seed);
  }
  ok = gtls_conn_write(c, data, sizeof data, &w) == GTLS_OK && w == sizeof data;
  for (i = 0; i < 40; i++) {
    int a = carry(c, s, chunk, back, &back_len);
    int b = carry(s, c, chunk, NULL, NULL);

    if (a == 0 && b == 0) {
      break;
    }
  }
  ok = ok && back_len == sizeof data && memcmp(back, data, sizeof data) == 0;
  back_len = 0;
  ok = ok && gtls_conn_write(s, data, 700, &w) == GTLS_OK && w == 700;
  for (i = 0; i < 40; i++) {
    int a = carry(s, c, chunk, back, &back_len);
    int b = carry(c, s, chunk, NULL, NULL);

    if (a == 0 && b == 0) {
      break;
    }
  }
  return ok && back_len == 700 && memcmp(back, data, 700) == 0;
}

/** The handshake messages of the type-22 records in @p log before the first ChangeCipherSpec. */
static size_t hs_before_ccs(const unsigned char * log, size_t n, unsigned char * out, size_t cap) {
  size_t at = 0, len = 0;

  if (n > MTLS_LOG) {
    return 0;
  }
  while (at + 5 <= n) {
    size_t rl = ((size_t)log[at + 3] << 8) | log[at + 4];

    if (at + 5 + rl > n || log[at] == 20) {
      break;
    }
    if (log[at] == 22 && len + rl <= cap) {
      memcpy(out + len, log + at + 5, rl);
      len += rl;
    }
    at += 5 + rl;
  }
  return len;
}

/** The offset of the @p k-th message (0-based) in @p hs, or n when there is none; its type and length out. */
static size_t nth_msg(const unsigned char * hs, size_t n, size_t k, unsigned * type, size_t * len) {
  size_t at = 0, i = 0;

  while (at + 4 <= n) {
    size_t ml = ((size_t)hs[at + 1] << 16) | ((size_t)hs[at + 2] << 8) | hs[at + 3];

    if (at + 4 + ml > n) {
      break;
    }
    if (i == k) {
      *type = hs[at];
      *len = 4 + ml;
      return at;
    }
    at += 4 + ml;
    i++;
  }
  *type = 0;
  *len = 0;
  return n;
}

/*
 * TLS 1.2: the client's CertificateVerify, verified by the probe over the
 * handshake messages from the ClientHello through the ClientKeyExchange as
 * they went over the wire (RFC 5246 section 7.4.8), and refused over those
 * bytes less one (so the check is seen to discriminate).
 */
static void cv12_independent(const Mtls * m, const unsigned char * clog, size_t clog_len, const unsigned char * slog,
    size_t slog_len) {
  static unsigned char chs[MTLS_LOG], shs[MTLS_LOG], tr[2 * MTLS_LOG];
  size_t cn = hs_before_ccs(clog, clog_len, chs, sizeof chs);
  size_t sn = hs_before_ccs(slog, slog_len, shs, sizeof shs);
  size_t off[4], len[4], k, tn = 0;
  unsigned type[4];
  GCERT_X509 leaf;
  int ok;

  for (k = 0; k < 4; k++) {
    off[k] = nth_msg(chs, cn, k, &type[k], &len[k]);
  }
  ok = type[0] == 1 && type[1] == 11 && type[2] == 16 && type[3] == 15 && sn != 0;
  check(ok, "TLS 1.2: the client sent ClientHello, Certificate, ClientKeyExchange and CertificateVerify in clear");
  if (!ok) {
    return;
  }
  memcpy(tr, chs + off[0], len[0]);
  tn = len[0];
  memcpy(tr + tn, shs, sn);
  tn += sn;
  memcpy(tr + tn, chs + off[1], len[1] + len[2]);   /* Certificate and ClientKeyExchange, adjacent */
  tn += len[1] + len[2];
  {
    const unsigned char * cv = chs + off[3] + 4;
    unsigned scheme = ((unsigned)cv[0] << 8) | cv[1];
    size_t sl = ((size_t)cv[2] << 8) | cv[3];

    printf("info TLS 1.2 client CertificateVerify scheme %04x\n", scheme);
    ok = 4 + sl == len[3] - 4 && gcert_x509_parse(m->cleaf, m->cleaf_len, &leaf) == GCERT_OK;
    check(ok && gcert_x509_verify_signature_tls12(&leaf, (GCERT_SigScheme)scheme, tr, tn, cv + 4, sl) == GCERT_OK,
        "TLS 1.2: the client's CertificateVerify verifies over the handshake as sent");
    check(ok && gcert_x509_verify_signature_tls12(&leaf, (GCERT_SigScheme)scheme, tr, tn - 1, cv + 4, sl) != GCERT_OK,
        "TLS 1.2: and not over one byte less");
  }
}

/** One handshake under @p mode, with or without a client identity, and what each end reports. */
static void client_auth_run(const char * dir, int v12, GTLS_ClientAuthMode mode, int with_id, size_t chunk) {
  static unsigned char clog[MTLS_LOG + 1], slog[MTLS_LOG + 1];
  size_t clog_len = 0, slog_len = 0;
  Mtls m;
  GTLS_Conn * c = NULL;
  GTLS_Conn * s = NULL;

  if (!mtls_init(&m, dir, v12, mode, with_id, 0, 0)) {
    return;
  }
  check(mtls_connect(&m, &c, &s, NULL, chunk, clog, &clog_len, slog, &slog_len), "the connections start");
  if (with_id || mode == GTLS_CLIENT_AUTH_REQUEST) {
    why(c, s);
  }
  if (with_id) {
    check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "an authenticated handshake completes");
    cauth_is(s, "server", GTLS_CLIENT_AUTH_AUTHENTICATED, "the server reports the client");
    cauth_is(c, "client", GTLS_CLIENT_AUTH_AUTHENTICATED, "the client reports what it sent");
    peer_leaf_is(&m, s, 1, "the server holds the client's certificate");
    check(mtls_data(c, s, chunk, 3), "data both ways after it");
    if (v12) {
      cv12_independent(&m, clog, clog_len, slog, slog_len);
    }
  } else if (mode == GTLS_CLIENT_AUTH_REQUEST) {
    check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "a declined handshake completes");
    cauth_is(s, "server", GTLS_CLIENT_AUTH_DECLINED, "the server reports a decline");
    cauth_is(c, "client", GTLS_CLIENT_AUTH_DECLINED_NONE_CONFIGURED, "the client reports why");
    peer_leaf_is(&m, s, 0, "and holds no client certificate");
    check(mtls_data(c, s, chunk, 5), "data both ways after it");
  } else {
    /* TLS 1.2 has no certificate_required: handshake_failure (RFC 5246 section 7.4.6). */
    unsigned alert = v12 ? GTLS_ALERT_HANDSHAKE_FAILURE : GTLS_ALERT_CERTIFICATE_REQUIRED;

    printf("info server: failure %d, alert %u; client: peer alert %u\n", (int)gtls_conn_failure(s),
        gtls_conn_alert(s), gtls_conn_peer_alert(c));
    check(!gtls_conn_is_connected(s) && gtls_conn_failure(s) == GTLS_ERR_CERT_REQUIRED && gtls_conn_alert(s) == alert,
        "the server refuses an empty Certificate");
    check(gtls_conn_peer_alert(c) == alert, "and the client is told why");
    cauth_is(s, "server", GTLS_CLIENT_AUTH_REFUSED, "the server reports a refusal");
  }
  gtls_conn_free(c);
  gtls_conn_free(s);
  mtls_free(&m);
}

/** A full authenticated handshake with a ticket, and a resumption of it that carries the identity. */
static void client_auth_resume(const char * dir, int v12, size_t chunk) {
  Mtls m;
  GTLS_Session * session = NULL;
  size_t round;

  if (!mtls_init(&m, dir, v12, GTLS_CLIENT_AUTH_REQUIRE, 1, 1, 0)) {
    return;
  }
  for (round = 0; round < 2; round++) {
    GTLS_Conn * c = NULL;
    GTLS_Conn * s = NULL;

    check(mtls_connect(&m, &c, &s, round == 1 ? session : NULL, chunk, NULL, NULL, NULL, NULL),
        "the connections start");
    why(c, s);
    check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s),
        round == 0 ? "an authenticated handshake with a ticket" : "a resumed authenticated handshake");
    check(gtls_conn_resumed(c) == (int)round && gtls_conn_resumed(s) == (int)round,
        round == 0 ? "is not resumed" : "is resumed on both ends");
    cauth_is(s, "server", GTLS_CLIENT_AUTH_AUTHENTICATED, "the server reports the client");
    cauth_is(c, "client", GTLS_CLIENT_AUTH_AUTHENTICATED, "the client reports its identity");
    peer_leaf_is(&m, s, 1, round == 0 ? "the server holds the client's certificate" : "the ticket carried it");
    check(mtls_data(c, s, chunk, (unsigned)round), "data both ways");
    if (round == 0) {
      check(gtls_conn_session_count(c) >= 1 && gtls_conn_session(c, 0, &session) == GTLS_OK,
          "the client keeps the ticket's session");
    }
    gtls_conn_free(c);
    gtls_conn_free(s);
  }
  gtls_session_free(session);
  mtls_free(&m);
}

/*
 * TLS 1.3 post-handshake authentication: a handshake that asks for nothing,
 * a KeyUpdate both ways with data across it, then a request after it,
 * answered with the identity (or, without one under REQUEST, declined), and
 * data after the answer.
 */
static void client_auth_pha(const char * dir, int with_id, size_t chunk) {
  Mtls m;
  GTLS_Conn * c = NULL;
  GTLS_Conn * s = NULL;
  GTLS_ClientAuthMode mode = with_id ? GTLS_CLIENT_AUTH_REQUIRE : GTLS_CLIENT_AUTH_REQUEST;
  size_t i;

  if (!mtls_init(&m, dir, 0, GTLS_CLIENT_AUTH_NONE, with_id, 0, 1)) {
    return;
  }
  check(mtls_connect(&m, &c, &s, NULL, chunk, NULL, NULL, NULL, NULL), "the connections start");
  why(c, s);
  check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "a handshake that asks for no certificate");
  cauth_is(s, "server", GTLS_CLIENT_AUTH_NOT_REQUESTED, "the server has asked for nothing");
  check(gtls_conn_key_update(c, 1) == GTLS_OK, "the client updates its keys and asks the server to");
  check(mtls_data(c, s, chunk, 7), "data both ways across the KeyUpdate");
  check(gtls_conn_request_client_auth(s, mode) == GTLS_OK, "the server asks for a certificate after the handshake");
  cauth_is(s, "server", GTLS_CLIENT_AUTH_PENDING, "the request is outstanding");
  for (i = 0; i < 40; i++) {
    int a = carry(s, c, chunk, NULL, NULL);
    int b = carry(c, s, chunk, NULL, NULL);

    if (a == 0 && b == 0) {
      break;
    }
  }
  why(c, s);
  check(gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "the connection goes on");
  if (with_id) {
    GTLS_PeerChain pc;

    cauth_is(s, "server", GTLS_CLIENT_AUTH_AUTHENTICATED, "the answer authenticates the client");
    cauth_is(c, "client", GTLS_CLIENT_AUTH_AUTHENTICATED, "the client reports what it sent");
    peer_leaf_is(&m, s, 1, "the server holds the client's certificate");
    memset(&pc, 0, sizeof pc);
    check(gtls_conn_peer_chain(s, &pc) == GTLS_OK && pc.count == 1 && pc.post_handshake == 1 && pc.path_count >= 1,
        "the chain is reported as the post-handshake one, with its path");
  } else {
    cauth_is(s, "server", GTLS_CLIENT_AUTH_DECLINED, "the answer declines");
    cauth_is(c, "client", GTLS_CLIENT_AUTH_DECLINED_NONE_CONFIGURED, "the client reports why");
    peer_leaf_is(&m, s, 0, "and the server holds no client certificate");
  }
  check(mtls_data(c, s, chunk, 11), "data both ways after the answer");
  gtls_conn_free(c);
  gtls_conn_free(s);
  mtls_free(&m);
}

/*
 * TLS 1.3 through the message interface, so the probe sees every handshake
 * message: the client's CertificateVerify verified by the probe over 64
 * spaces, RFC 8446's client context string, a zero byte and the SHA-256 of
 * ClientHello through the client's Certificate (section 4.4.3), and refused
 * under the server's context string.
 */
static void cv13_independent(const char * dir) {
  static unsigned char logs[2][GTLS_EPOCH_COUNT][MTLS_LOG];
  size_t lens[2][GTLS_EPOCH_COUNT];
  Mtls m;
  GTLS_Conn * c = NULL;
  GTLS_Conn * s = NULL;
  size_t round;
  int overflow = 0;

  memset(lens, 0, sizeof lens);
  if (!mtls_init(&m, dir, 0, GTLS_CLIENT_AUTH_REQUIRE, 1, 0, 0)) {
    return;
  }
  check(gtls_conn_new(m.cctx, m.host, strlen(m.host), &c) == GTLS_OK && gtls_conn_new_server(m.sctx, &s) == GTLS_OK &&
      gtls_conn_start(c) == GTLS_OK && gtls_conn_start(s) == GTLS_OK, "message-interface connections start");
  for (round = 0; round < 50; round++) {
    size_t moved = 0;
    int d, e;

    for (d = 0; d < 2; d++) {
      GTLS_Conn * from = d == 0 ? c : s;
      GTLS_Conn * to = d == 0 ? s : c;

      for (e = 0; e < GTLS_EPOCH_COUNT; e++) {
        const unsigned char * p = NULL;
        size_t n = 0;

        if (gtls_conn_pending_output(from, (GTLS_Epoch)e, &p, &n) != GTLS_OK || n == 0) {
          continue;
        }
        if (lens[d][e] + n <= MTLS_LOG) {
          memcpy(logs[d][e] + lens[d][e], p, n);
          lens[d][e] += n;
        } else {
          overflow = 1;
        }
        (void)gtls_conn_feed(to, (GTLS_Epoch)e, p, n, 1700000000);
        (void)gtls_conn_consume_output(from, (GTLS_Epoch)e, n);
        moved += n;
      }
    }
    if (moved == 0) {
      break;
    }
  }
  check(!overflow && gtls_conn_is_connected(c) && gtls_conn_is_connected(s), "an authenticated handshake over messages");
  cauth_is(s, "server", GTLS_CLIENT_AUTH_AUTHENTICATED, "the server reports the client");
  {
    static const char label[] = "TLS 1.3, client CertificateVerify";
    static const char other[] = "TLS 1.3, server CertificateVerify";
    const unsigned char * chs = logs[0][GTLS_EPOCH_HANDSHAKE];
    size_t chn = lens[0][GTLS_EPOCH_HANDSHAKE];
    size_t o0, o1, o2, l0, l1, l2;
    unsigned t0, t1, t2;
    unsigned char content[64 + sizeof label + 32];
    GSEC_Sha256 h;
    GCERT_X509 leaf;
    int ok;

    o0 = nth_msg(chs, chn, 0, &t0, &l0);
    o1 = nth_msg(chs, chn, 1, &t1, &l1);
    o2 = nth_msg(chs, chn, 2, &t2, &l2);
    (void)o2;
    ok = t0 == 11 && t1 == 15 && t2 == 20 && o0 == 0;
    check(ok, "the client's flight is Certificate, CertificateVerify, Finished");
    if (ok) {
      const unsigned char * cv = chs + o1 + 4;
      unsigned scheme = ((unsigned)cv[0] << 8) | cv[1];
      size_t sl = ((size_t)cv[2] << 8) | cv[3];

      printf("info TLS 1.3 client CertificateVerify scheme %04x\n", scheme);
      memset(content, 0x20, 64);
      memcpy(content + 64, label, sizeof label);
      ok = gsec_sha256_init(&h) == GSEC_OK &&
          gsec_sha256_update(&h, logs[0][GTLS_EPOCH_INITIAL], lens[0][GTLS_EPOCH_INITIAL]) == GSEC_OK &&
          gsec_sha256_update(&h, logs[1][GTLS_EPOCH_INITIAL], lens[1][GTLS_EPOCH_INITIAL]) == GSEC_OK &&
          gsec_sha256_update(&h, logs[1][GTLS_EPOCH_HANDSHAKE], lens[1][GTLS_EPOCH_HANDSHAKE]) == GSEC_OK &&
          gsec_sha256_update(&h, chs, l0) == GSEC_OK && gsec_sha256_final(&h, content + 64 + sizeof label) == GSEC_OK &&
          4 + sl == l1 - 4 && gcert_x509_parse(m.cleaf, m.cleaf_len, &leaf) == GCERT_OK;
      check(ok && gcert_x509_verify_signature(&leaf, (GCERT_SigScheme)scheme, content, sizeof content, cv + 4, sl) ==
          GCERT_OK, "TLS 1.3: the client's CertificateVerify verifies under the client context string");
      memcpy(content + 64, other, sizeof other);
      check(ok && gcert_x509_verify_signature(&leaf, (GCERT_SigScheme)scheme, content, sizeof content, cv + 4, sl) !=
          GCERT_OK, "TLS 1.3: and not under the server's");
    }
  }
  gtls_conn_free(c);
  gtls_conn_free(s);
  mtls_free(&m);
}

static void client_auth(const char * dir) {
  int v12;

  for (v12 = 0; v12 < 2; v12++) {
    const char * v = v12 ? "TLS 1.2" : "TLS 1.3";

    printf("-- %s client authentication: required and given, feed size 5\n", v);
    client_auth_run(dir, v12, GTLS_CLIENT_AUTH_REQUIRE, 1, 5);
    printf("-- %s client authentication: required and given, whole and one byte at a time\n", v);
    client_auth_run(dir, v12, GTLS_CLIENT_AUTH_REQUIRE, 1, 0);
    client_auth_run(dir, v12, GTLS_CLIENT_AUTH_REQUIRE, 1, 1);
    printf("-- %s client authentication: requested and declined, feed size 5\n", v);
    client_auth_run(dir, v12, GTLS_CLIENT_AUTH_REQUEST, 0, 5);
    printf("-- %s client authentication: required and refused for an empty Certificate, feed size 5\n", v);
    client_auth_run(dir, v12, GTLS_CLIENT_AUTH_REQUIRE, 0, 5);
    printf("-- %s client authentication: a ticket carrying the identity, resumed, feed size 5\n", v);
    client_auth_resume(dir, v12, 5);
  }
  printf("-- TLS 1.3 client authentication: the client's CertificateVerify, checked by the probe\n");
  cv13_independent(dir);
  printf("-- TLS 1.3 post-handshake authentication after a KeyUpdate, feed size 5 and one byte at a time\n");
  client_auth_pha(dir, 1, 5);
  client_auth_pha(dir, 1, 1);
  printf("-- TLS 1.3 post-handshake authentication declined, feed size 5\n");
  client_auth_pha(dir, 0, 5);
}

int main(int argc, char ** argv) {
  const char * dir = argc > 1 ? argv[1] : ".";
  size_t chunks[] = {0, 1, 7};
  size_t i;

  check(gtls_selftest() == GTLS_OK, "the library's self test");
  printf("sizeof(size_t) %zu\n", sizeof(size_t));
  for (i = 0; i < 3; i++) {
    printf("-- simple 1-RTT, feed size %zu\n", chunks[i]);
    trace(dir, "simple-1rtt", 0, chunks[i]);
    printf("-- HelloRetryRequest, feed size %zu\n", chunks[i]);
    trace(dir, "hrr", 1, chunks[i]);
  }
  printf("-- records\n");
  records(dir);
  for (i = 0; i < 3; i++) {
    printf("-- the RFC's server as messages, feed size %zu\n", chunks[i]);
    rfc_server(dir, 0, chunks[i]);
    printf("-- the RFC's server as records, feed size %zu\n", chunks[i]);
    rfc_server(dir, 1, chunks[i]);
  }
  {
    static const GTLS_Suite suites[3] = {GTLS_SUITE_AES_128_GCM_SHA256, GTLS_SUITE_AES_256_GCM_SHA384,
        GTLS_SUITE_CHACHA20_POLY1305_SHA256};
    static const GTLS_Group groups[3] = {GTLS_GROUP_X25519, GTLS_GROUP_SECP256R1, GTLS_GROUP_SECP384R1};
    size_t j;

    for (i = 0; i < 3; i++) {
      for (j = 0; j < 3; j++) {
        printf("-- loopback, suite %zu, group %zu, feed size 5\n", i, j);
        loopback(dir, suites[i], groups[j], 5, 0);
      }
    }
    printf("-- loopback with a HelloRetryRequest, whole and one byte at a time\n");
    loopback(dir, GTLS_SUITE_AES_128_GCM_SHA256, GTLS_GROUP_X25519, 0, 1);
    loopback(dir, GTLS_SUITE_CHACHA20_POLY1305_SHA256, GTLS_GROUP_X25519, 1, 1);
    printf("-- RFC 8448's resumed handshake\n");
    resumption_known_answers(dir);
    for (i = 0; i < 3; i++) {
      for (j = 0; j < 3; j++) {
        printf("-- resumption, suite %zu, group %zu, feed size 5\n", i, j);
        resume_loopback(dir, suites[i], groups[j], 5, 0, 0);
      }
    }
    printf("-- resumption after a HelloRetryRequest, whole and one byte at a time\n");
    resume_loopback(dir, GTLS_SUITE_AES_256_GCM_SHA384, GTLS_GROUP_X25519, 0, 1, 0);
    resume_loopback(dir, GTLS_SUITE_CHACHA20_POLY1305_SHA256, GTLS_GROUP_X25519, 1, 1, 0);
    printf("-- RFC 8448's 0-RTT trace\n");
    early_known_answers(dir);
    for (i = 0; i < 3; i++) {
      for (j = 0; j < 3; j++) {
        printf("-- early data, suite %zu, group %zu, feed size 5\n", i, j);
        resume_loopback(dir, suites[i], groups[j], 5, 0, 1);
      }
    }
    printf("-- early data, whole and one byte at a time\n");
    resume_loopback(dir, GTLS_SUITE_AES_128_GCM_SHA256, GTLS_GROUP_X25519, 0, 0, 1);
    resume_loopback(dir, GTLS_SUITE_CHACHA20_POLY1305_SHA256, GTLS_GROUP_SECP256R1, 1, 0, 1);
    printf("-- early data refused after a HelloRetryRequest, whole and one byte at a time\n");
    resume_loopback(dir, GTLS_SUITE_AES_256_GCM_SHA384, GTLS_GROUP_X25519, 0, 1, 1);
    resume_loopback(dir, GTLS_SUITE_CHACHA20_POLY1305_SHA256, GTLS_GROUP_X25519, 1, 1, 1);
  }
  printf("-- TLS 1.2: OpenSSL's AES-128-GCM handshake\n");
  trace12(dir, "c02b", GTLS_HASH_SHA256, 16, 4);
  printf("-- TLS 1.2: OpenSSL's AES-256-GCM handshake\n");
  trace12(dir, "c030", GTLS_HASH_SHA384, 32, 4);
  printf("-- TLS 1.2: OpenSSL's ChaCha20-Poly1305 handshake\n");
  trace12(dir, "cca8", GTLS_HASH_SHA256, 32, 12);
  {
    static const struct {
      GTLS_Tls12Suite suite;
      const char * cred;
      const char * host;
      GTLS_Group group;
    } s12[6] = {
      {GTLS_TLS12_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, "p256", "www.example.com", GTLS_GROUP_X25519},
      {GTLS_TLS12_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, "p384", "p384.example.com", GTLS_GROUP_SECP384R1},
      {GTLS_TLS12_ECDHE_RSA_WITH_AES_128_GCM_SHA256, "rsa", "rsa.example.com", GTLS_GROUP_SECP256R1},
      {GTLS_TLS12_ECDHE_RSA_WITH_AES_256_GCM_SHA384, "rsa", "rsa.example.com", GTLS_GROUP_X25519},
      {GTLS_TLS12_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256, "rsa", "rsa.example.com", GTLS_GROUP_SECP384R1},
      {GTLS_TLS12_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256, "ed", "ed.example.com", GTLS_GROUP_X25519},
    };

    for (i = 0; i < 6; i++) {
      printf("-- TLS 1.2 loopback and resumption, suite %04x, feed size 5\n", (unsigned)s12[i].suite);
      loopback12(dir, s12[i].suite, s12[i].cred, s12[i].host, s12[i].group, 5);
    }
    printf("-- TLS 1.2 loopback and resumption, whole and one byte at a time\n");
    loopback12(dir, s12[0].suite, s12[0].cred, s12[0].host, s12[0].group, 0);
    loopback12(dir, s12[4].suite, s12[4].cred, s12[4].host, s12[4].group, 1);
  }
  client_auth(dir);
  printf("%d checks failed\n", failures);
  return failures == 0 ? 0 : 1;
}
