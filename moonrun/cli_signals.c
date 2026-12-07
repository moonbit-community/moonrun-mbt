/* The standalone executable owns OS signal handlers. The embedding library
 * only accepts explicit, per-run delivery and never installs these handlers. */
#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#ifdef _WIN32
#include <windows.h>
static SRWLOCK signal_lock = SRWLOCK_INIT;
static unsigned interests, pending;

static BOOL WINAPI relay_handler(DWORD signal) {
  unsigned bit;
  switch (signal) {
    case CTRL_C_EVENT: bit = 1; break;
    case CTRL_CLOSE_EVENT: bit = 4; break;
    case CTRL_BREAK_EVENT: bit = 8; break;
    default: return FALSE;
  }
  AcquireSRWLockExclusive(&signal_lock);
  BOOL subscribed = (interests & bit) != 0;
  if (subscribed) pending |= bit;
  ReleaseSRWLockExclusive(&signal_lock);
  return subscribed;
}

MOONBIT_FFI_EXPORT int32_t moonrun_cli_signal_open(void) {
  return SetConsoleCtrlHandler(relay_handler, TRUE);
}
MOONBIT_FFI_EXPORT void moonrun_cli_signal_set(unsigned mask) {
  AcquireSRWLockExclusive(&signal_lock);
  interests = mask;
  pending &= mask;
  ReleaseSRWLockExclusive(&signal_lock);
}
MOONBIT_FFI_EXPORT int32_t moonrun_cli_signal_take(void) {
  AcquireSRWLockExclusive(&signal_lock);
  unsigned result = pending;
  pending = 0;
  ReleaseSRWLockExclusive(&signal_lock);
  return (int32_t)result;
}
MOONBIT_FFI_EXPORT void moonrun_cli_signal_close(void) {
  SetConsoleCtrlHandler(relay_handler, FALSE);
}
#else
#include <signal.h>
#include <unistd.h>
#include <stdatomic.h>
static const int relay_signals[] = { SIGINT, SIGTERM, SIGHUP };
static struct sigaction previous[3];
static unsigned interests;
static _Atomic unsigned pending;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "signal handler requires lock-free atomics");

static void relay_handler(int signal) {
  unsigned bit = signal == SIGINT ? 1 : signal == SIGTERM ? 2 : 4;
  atomic_fetch_or(&pending, bit);
}

MOONBIT_FFI_EXPORT int32_t moonrun_cli_signal_open(void) { return 1; }
MOONBIT_FFI_EXPORT void moonrun_cli_signal_set(unsigned mask) {
  struct sigaction action = {0};
  action.sa_handler = relay_handler;
  sigemptyset(&action.sa_mask);
  action.sa_flags = SA_RESTART;
  for (int i = 0; i < 3; ++i) {
    unsigned bit = 1u << i;
    if ((mask ^ interests) & bit) {
      if (mask & bit) sigaction(relay_signals[i], &action, &previous[i]);
      else sigaction(relay_signals[i], &previous[i], NULL);
    }
  }
  interests = mask;
  atomic_fetch_and(&pending, mask);
}
MOONBIT_FFI_EXPORT int32_t moonrun_cli_signal_take(void) {
  return (int32_t)atomic_exchange(&pending, 0);
}
MOONBIT_FFI_EXPORT void moonrun_cli_signal_close(void) {
  moonrun_cli_signal_set(0);
}
#endif
MOONBIT_FFI_EXPORT void moonrun_native_terminate_process_by_signal(int signal_code) {
  fflush(NULL);
#ifdef _WIN32
  (void)signal_code;
  ExitProcess(STATUS_CONTROL_C_EXIT);
#else
  struct sigaction action = {0}; action.sa_handler = SIG_DFL;
  sigemptyset(&action.sa_mask); sigaction(signal_code, &action, NULL);
  sigset_t mask; sigemptyset(&mask); sigaddset(&mask, signal_code);
  pthread_sigmask(SIG_UNBLOCK, &mask, NULL);
  raise(signal_code);
  _exit(128 + signal_code);
#endif
}
