/*
 * The fiber checks that run under qemu-user, in plain C.
 *
 * test-fiber.cpp is the full suite, but it is C++ and GoogleTest, and the
 * ghoti-xarch image has only C cross compilers.  This is the part of it that
 * is about the architecture: the switch, the floating-point control state,
 * the guard page and the thread pin.  suite/tools/xarch/fiber.sh builds it for
 * aarch64 and runs it under qemu-aarch64, and builds it for the host as the
 * control.
 *
 * Exit status: 0 when every check passed, otherwise the number that failed.
 * Each check prints one line, `ok` or `FAIL`, so a run that did not execute a
 * check cannot be mistaken for one that passed it.
 */

#define _GNU_SOURCE

#include <errno.h>
#include <fenv.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include <ghoti.io/cutil/fiber.h>

#include "fiber-regs.h"

#if defined(__x86_64__) || defined(__i386__)
#include <xmmintrin.h>
#define GCU_CHECK_X86 1
#endif

static int failures = 0;

static void check(int ok, const char * name) {
  printf("%-4s %s\n", ok ? "ok" : "FAIL", name);
  if (!ok) {
    failures++;
  }
}

//
// The rounding mode, read from the arithmetic and not only from fegetround().
// Adding numbers whose result depends on the mode is what shows that the
// hardware register, not just a copy of it, was switched.
//

enum { kNearest = 0, kUp = 1, kDown = 2, kZero = 3, kBad = -1 };

static int fe_value(int mode) {
  switch (mode) {
    case kUp: return FE_UPWARD;
    case kDown: return FE_DOWNWARD;
    case kZero: return FE_TOWARDZERO;
    default: return FE_TONEAREST;
  }
}

__attribute__((noinline)) static int double_mode(void) {
  volatile double one = 1.0;
  volatile double minus_one = -1.0;
  volatile double tiny = 0x1p-60;
  volatile double three_quarters = 0x1.8p-53;
  volatile double x = one + tiny;
  volatile double y = minus_one - tiny;
  volatile double z = one + three_quarters;
  int up_x = x > 1.0;
  int down_y = y < -1.0;
  int up_z = z > 1.0;
  if (!up_x && !down_y && up_z) return kNearest;
  if (up_x && !down_y && up_z) return kUp;
  if (!up_x && down_y && !up_z) return kDown;
  if (!up_x && !down_y && !up_z) return kZero;
  return kBad;
}

#ifdef GCU_CHECK_X86
__attribute__((noinline, target("sse"))) static int mxcsr_mode(void) {
  switch (_MM_GET_ROUNDING_MODE()) {
    case _MM_ROUND_UP: return kUp;
    case _MM_ROUND_DOWN: return kDown;
    case _MM_ROUND_TOWARD_ZERO: return kZero;
    default: return kNearest;
  }
}

static int x87_mode(void) {
  uint16_t cw;
  __asm__ volatile("fnstcw %0" : "=m"(cw));
  static const int modes[4] = {kNearest, kDown, kUp, kZero};
  return modes[(cw >> 10) & 3];
}
#endif

static int mode_says(int expected) {
  int fe = fegetround() == fe_value(expected);
  int arith = double_mode() == expected;
#ifdef GCU_CHECK_X86
  if (__builtin_cpu_supports("sse")) {
    arith = arith && mxcsr_mode() == expected;
  }
  arith = arith && x87_mode() == expected;
#endif
  return fe && arith;
}

//
// Round trip.
//

static int step;

static void round_trip_entry(void * arg) {
  (void)arg;
  step = 1;
  gcu_fiber_yield();
  step = 2;
  gcu_fiber_yield();
  step = 3;
}

static void check_round_trip(void) {
  GCU_Fiber * f = NULL;
  int ok = gcu_fiber_create(&f, round_trip_entry, NULL,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  ok = ok && step == 0 && !gcu_fiber_is_finished(f);
  ok = ok && gcu_fiber_switch_to(f) == GCU_FIBER_OK && step == 1;
  ok = ok && gcu_fiber_switch_to(f) == GCU_FIBER_OK && step == 2;
  ok = ok && !gcu_fiber_is_finished(f);
  ok = ok && gcu_fiber_switch_to(f) == GCU_FIBER_OK && step == 3;
  ok = ok && gcu_fiber_is_finished(f);
  ok = ok && gcu_fiber_switch_to(f) == GCU_FIBER_ERR_STATE;
  // Unconditionally: a failed chain above must not leak the mapping.
  ok = (gcu_fiber_destroy(f) == GCU_FIBER_OK) && ok;
  check(ok, "round trip: each leg runs once, finished is reported");
}

//
// Callee-saved registers survive a switch; see cutil's test/fiber-regs.h.
//

static GCU_Fiber * regs_fiber;
static int regs_changed_in_fiber;

static void switch_thunk(void) { gcu_fiber_switch_to(regs_fiber); }
static void yield_thunk(void) { gcu_fiber_yield(); }

static void regs_entry(void * arg) {
  (void)arg;
  for (int i = 0; i < 100; i++) {
    GCU_Test_Regs in, out;
    gcu_test_regs_fill(0x70 + i, &in);
    gcu_test_regs_across(yield_thunk, &in, &out);
    regs_changed_in_fiber += gcu_test_regs_changed(&in, &out);
  }
}

static void check_registers_survive(void) {
  int ok = gcu_fiber_create(&regs_fiber, regs_entry, NULL,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  int changed_in_caller = 0;
  for (int i = 0; ok && i < 100; i++) {
    GCU_Test_Regs in, out;
    gcu_test_regs_fill(0x20 + i, &in);
    gcu_test_regs_across(switch_thunk, &in, &out);
    changed_in_caller += gcu_test_regs_changed(&in, &out);
  }
  ok = ok && gcu_fiber_switch_to(regs_fiber) == GCU_FIBER_OK;
  ok = ok && gcu_fiber_is_finished(regs_fiber);
  // Unconditionally, so a failed chain above does not leak the mapping.
  ok = (gcu_fiber_destroy(regs_fiber) == GCU_FIBER_OK) && ok;
  check(ok && changed_in_caller == 0 && regs_changed_in_fiber == 0,
    "callee-saved registers survive switches in both directions");
}

//
// Floating-point isolation.
//

typedef struct {
  int mode;
  int rounds;
  int wrong;
} Rounding;

static void rounding_entry(void * arg) {
  Rounding * r = (Rounding *)arg;
  fesetround(fe_value(r->mode));
  for (int i = 0; i < r->rounds; i++) {
    if (!mode_says(r->mode)) r->wrong++;
    gcu_fiber_yield();
  }
  if (!mode_says(r->mode)) r->wrong++;
}

static void check_rounding_isolation(void) {
  Rounding a = {kUp, 200, 0};
  Rounding b = {kDown, 200, 0};
  GCU_Fiber * fa = NULL;
  GCU_Fiber * fb = NULL;
  int ok = gcu_fiber_create(&fa, rounding_entry, &a,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  ok = ok && gcu_fiber_create(&fb, rounding_entry, &b,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  fesetround(FE_TOWARDZERO);
  ok = ok && mode_says(kZero);
  int caller_wrong = 0;
  for (int i = 0; ok && i < 200; i++) {
    ok = gcu_fiber_switch_to(fa) == GCU_FIBER_OK;
    if (!mode_says(kZero)) caller_wrong++;
    ok = ok && gcu_fiber_switch_to(fb) == GCU_FIBER_OK;
    if (!mode_says(kZero)) caller_wrong++;
  }
  ok = ok && gcu_fiber_switch_to(fa) == GCU_FIBER_OK;
  ok = ok && gcu_fiber_switch_to(fb) == GCU_FIBER_OK;
  int caller_end = mode_says(kZero);
  fesetround(FE_TONEAREST);
  check(ok && a.wrong == 0, "rounding: the upward fiber keeps its mode");
  check(ok && b.wrong == 0, "rounding: the downward fiber keeps its mode");
  check(ok && caller_wrong == 0 && caller_end,
    "rounding: the resumer's mode is untouched by either fiber");
  gcu_fiber_destroy(fa);
  gcu_fiber_destroy(fb);
}

static void new_fiber_mode_entry(void * arg) {
  *(int *)arg = mode_says(kNearest);
}

static void check_new_fiber_default_mode(void) {
  int nearest = 0;
  GCU_Fiber * f = NULL;
  fesetround(FE_UPWARD);
  int ok = gcu_fiber_create(&f, new_fiber_mode_entry, &nearest,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  ok = ok && gcu_fiber_switch_to(f) == GCU_FIBER_OK;
  int creator_kept = mode_says(kUp);
  fesetround(FE_TONEAREST);
  check(ok && nearest && creator_kept,
    "rounding: a new fiber starts in the default mode, not its creator's");
  gcu_fiber_destroy(f);
}

//
// Guard page.
//

static volatile long overflow_limit = LONG_MAX;

__attribute__((noinline)) static long overflow_recurse(long depth) {
  volatile char pad[512];
  pad[0] = (char)depth;
  if (depth >= overflow_limit) {
    return pad[0];
  }
  return overflow_recurse(depth + 1) + pad[0];
}

static void overflow_entry(void * arg) {
  (void)arg;
  overflow_recurse(0);
}

static void check_guard_page(void) {
  fflush(NULL);
  pid_t pid = fork();
  if (pid == 0) {
    alarm(60);
    signal(SIGSEGV, SIG_DFL);
    GCU_Fiber * f = NULL;
    if (gcu_fiber_create(&f, overflow_entry, NULL,
          GCU_FIBER_MIN_STACK_SIZE * 2, NULL) != GCU_FIBER_OK) {
      _exit(70);
    }
    gcu_fiber_switch_to(f);
    _exit(71); // ran past the end of its stack
  }
  int status = 0;
  int ok = pid > 0 && waitpid(pid, &status, 0) == pid &&
           WIFSIGNALED(status) && WTERMSIG(status) == SIGSEGV;
  check(ok, "guard page: overflowing a fiber stack dies on SIGSEGV");
}

//
// Thread pin.
//

typedef struct {
  GCU_Fiber * fiber;
  GCU_Fiber_Result resumed;
  GCU_Fiber_Result destroyed;
  GCU_Fiber * current;
} PinProbe;

static int pin_ticks;

static void pin_entry(void * arg) {
  (void)arg;
  pin_ticks++;
  gcu_fiber_yield();
  pin_ticks++;
}

static void * pin_thread(void * arg) {
  PinProbe * p = (PinProbe *)arg;
  p->resumed = gcu_fiber_switch_to(p->fiber);
  p->destroyed = gcu_fiber_destroy(p->fiber);
  p->current = gcu_fiber_current();
  return NULL;
}

static void check_thread_pin(void) {
  PinProbe p = {NULL, GCU_FIBER_OK, GCU_FIBER_OK, (GCU_Fiber *)1};
  int ok = gcu_fiber_create(&p.fiber, pin_entry, NULL,
    GCU_FIBER_DEFAULT_STACK_SIZE, NULL) == GCU_FIBER_OK;
  ok = ok && gcu_fiber_switch_to(p.fiber) == GCU_FIBER_OK && pin_ticks == 1;
  pthread_t t;
  ok = ok && pthread_create(&t, NULL, pin_thread, &p) == 0;
  ok = ok && pthread_join(t, NULL) == 0;
  check(ok && p.resumed == GCU_FIBER_ERR_THREAD &&
        p.destroyed == GCU_FIBER_ERR_THREAD && p.current == NULL &&
        pin_ticks == 1,
    "thread pin: resume and destroy from another thread are refused");
  // Untouched: it resumes here, where it was left, and finishes.
  ok = ok && gcu_fiber_switch_to(p.fiber) == GCU_FIBER_OK && pin_ticks == 2;
  ok = ok && gcu_fiber_is_finished(p.fiber);
  ok = ok && gcu_fiber_destroy(p.fiber) == GCU_FIBER_OK;
  check(ok, "thread pin: the refused fiber still runs on its own thread");
}

int main(void) {
  printf("fiber-check: %s, GCU_FIBER_SUPPORTED=%d\n",
#if defined(__aarch64__)
    "aarch64",
#elif defined(__x86_64__)
    "x86_64",
#elif defined(__i386__)
    "i686",
#elif defined(__powerpc64__)
    "powerpc64",
#elif defined(__powerpc__)
    "powerpc",
#elif defined(__s390x__)
    "s390x",
#elif defined(__sparc__)
    "sparc64",
#else
    "other",
#endif
    GCU_FIBER_SUPPORTED);
#ifdef GCU_TEST_REGS
  printf("fiber-check: vector registers %s\n",
    gcu_test_regs_vectors() ? "checked" : "not part of this check");
#endif
  if (!GCU_FIBER_SUPPORTED) {
    printf("FAIL fibers are not supported here\n");
    return 1;
  }
  check_round_trip();
  check_registers_survive();
  check_rounding_isolation();
  check_new_fiber_default_mode();
  check_guard_page();
  check_thread_pin();
  printf("fiber-check: %d failed\n", failures);
  return failures;
}
