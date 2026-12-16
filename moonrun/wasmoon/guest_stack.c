#include <moonbit.h>
#include <stdint.h>
#include <string.h>

// Wasmoon 0.23 hostcall_import_trampoline.mbt places the return PC after
// the 16-byte aligned value vector and one saved register/padding slot.
extern int wasmoon_native_fiber_stack_bounds(uintptr_t *, uintptr_t *, uintptr_t *, size_t *);
extern int64_t wasmoon_jit_get_hostcall_values_ptr(void);
extern int32_t wasmoon_jit_get_hostcall_num_args(void);
extern int32_t wasmoon_jit_get_hostcall_num_results(void);

// Use the same immutable exception reference as catch_ref and throw_ref.
// Only called inside a hostcall after the JIT has staged the exception.
typedef struct jit_context jit_context_t;
extern jit_context_t *get_current_jit_context(void);
extern int64_t exception_capture_current(jit_context_t *);

MOONBIT_FFI_EXPORT int64_t moonrun_capture_pending_exception(void) {
  return exception_capture_current(get_current_jit_context());
}

static uintptr_t guest_sp(uintptr_t *top) {
  uintptr_t low;
  if (!wasmoon_native_fiber_stack_bounds(&low, top, NULL, NULL)) return 0;
  uintptr_t values = (uintptr_t)wasmoon_jit_get_hostcall_values_ptr();
  size_t slots = (size_t)wasmoon_jit_get_hostcall_num_args() + wasmoon_jit_get_hostcall_num_results();
  size_t bytes = ((slots * 8 + 15) & ~(size_t)15) + 16;
  if (values < low || values >= *top || bytes > *top - values) return 0;
  return values + bytes;
}

MOONBIT_FFI_EXPORT int64_t moonrun_guest_call_pc(void) {
  uintptr_t high, sp = guest_sp(&high);
  int64_t pc = 0;
  if (sp) memcpy(&pc, (void *)(sp - 8), 8);
  return pc;
}

MOONBIT_FFI_EXPORT int32_t moonrun_guest_return_pcs(int32_t size, int64_t *pcs, int32_t capacity) {
  uintptr_t high, sp = guest_sp(&high);
  // Both JIT targets save [previous FP, return PC] at the top of the
  // caller frame. x64 CALL pushes its PC outside the reported frame size.
  uintptr_t bytes = (uint32_t)size;
#if defined(__x86_64__) || defined(_M_X64)
  bytes += 8;
#endif
  if (!sp || bytes < 16 || bytes > high - sp) return 1;
  uintptr_t fp = sp + bytes - 16;
  int32_t count = 1;
  while (count < capacity && fp >= sp && fp < high && !(fp % sizeof(uintptr_t)) &&
         high - fp >= 2 * sizeof(uintptr_t)) {
    uintptr_t record[2];
    memcpy(record, (void *)fp, sizeof(record));
    if (!record[1]) break;
    pcs[count++] = (int64_t)record[1];
    if (record[0] <= fp) break;
    fp = record[0];
  }
  return count;
}
