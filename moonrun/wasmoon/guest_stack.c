#include <moonbit.h>
#include <stdint.h>
#include <string.h>

extern int wasmoon_native_fiber_stack_bounds(uintptr_t *, uintptr_t *, uintptr_t *, size_t *);

// Use the same immutable exception reference as catch_ref and throw_ref.
// Only called inside a hostcall after the JIT has staged the exception.
typedef struct jit_context jit_context_t;
extern jit_context_t *get_current_jit_context(void);
extern int64_t exception_capture_current(jit_context_t *);

MOONBIT_FFI_EXPORT int64_t moonrun_capture_pending_exception(void) {
  return exception_capture_current(get_current_jit_context());
}

// Wasmoon 0.25 no longer publishes the hostcall's argument vector in TLS.
// Unwind the native callback up to the import trampoline. It preserves the
// guest frame pointer and places the value vector at its stack pointer.
extern int64_t wasmoon_jit_get_hostcall_ptr(void);
typedef struct {
  uintptr_t sp;
  uintptr_t fp;
} guest_frame;

#if defined(_WIN32)
#include <windows.h>
static uintptr_t unwrap_windows_thunk(uintptr_t addr) {
  for (int i = 0; addr && i < 4; i++) {
    const uint8_t *code = (const uint8_t *)addr;
    // Follow MSVC /INCREMENTAL @ILT jump thunks (E9 <rel32> or EB <rel8>).
    if (code[0] == 0xE9) {
      int32_t disp;
      memcpy(&disp, code + 1, sizeof(disp));
      addr = (uintptr_t)(code + 5 + (intptr_t)disp);
      continue;
    }
    if (code[0] == 0xEB) {
      int8_t disp = (int8_t)code[1];
      addr = (uintptr_t)(code + 2 + (intptr_t)disp);
      continue;
    }
    // Follow import table jump stubs ([48] FF 25 <rip_rel32>).
    const uint8_t *jmp = (code[0] == 0x48) ? code + 1 : code;
    if (jmp[0] == 0xFF && jmp[1] == 0x25) {
      int32_t disp;
      memcpy(&disp, jmp + 2, sizeof(disp));
      uintptr_t slot = (uintptr_t)(jmp + 6 + (intptr_t)disp);
      memcpy(&addr, (const void *)slot, sizeof(addr));
      continue;
    }
    break;
  }
  DWORD64 base;
  PRUNTIME_FUNCTION fn = RtlLookupFunctionEntry((DWORD64)addr, &base, NULL);
  return fn ? (uintptr_t)(base + fn->BeginAddress) : addr;
}

static guest_frame hostcall_caller(void) {
  uintptr_t target = unwrap_windows_thunk((uintptr_t)wasmoon_jit_get_hostcall_ptr());
  CONTEXT ctx;
  RtlCaptureContext(&ctx);
  for (int i = 0; i < 128; i++) {
    DWORD64 base;
    PRUNTIME_FUNCTION fn = RtlLookupFunctionEntry(ctx.Rip, &base, NULL);
    if (!fn) break;
    PVOID data;
    DWORD64 frame;
    int bridge = base + fn->BeginAddress == target;
    RtlVirtualUnwind(UNW_FLAG_NHANDLER, base, ctx.Rip, fn, &ctx, &data, &frame, NULL);
    if (bridge) return (guest_frame){ctx.Rsp, ctx.Rbp};
  }
  return (guest_frame){0};
}
#elif defined(__APPLE__)
#include <libunwind.h>
static guest_frame hostcall_caller(void) {
  unw_context_t ctx;
  unw_cursor_t cursor;
  unw_getcontext(&ctx);
  unw_init_local(&cursor, &ctx);
  for (int i = 0; i < 128; i++) {
    unw_proc_info_t info;
    if (unw_get_proc_info(&cursor, &info) < 0) break;
    // The JIT trampoline has no unwind record. A zero step still restores
    // its registers on Darwin. Never step beyond this boundary.
    int step = unw_step(&cursor);
    if (step < 0) break;
    if (info.start_ip == (uintptr_t)wasmoon_jit_get_hostcall_ptr()) {
      unw_word_t sp, fp;
#if defined(__aarch64__)
      int reg = UNW_ARM64_FP;
#else
      int reg = UNW_X86_64_RBP;
#endif
      if (unw_get_reg(&cursor, UNW_REG_SP, &sp) == 0 &&
          unw_get_reg(&cursor, reg, &fp) == 0) return (guest_frame){sp, fp};
      break;
    }
    if (!step) break;
  }
  return (guest_frame){0};
}
#else
#include <unwind.h>
static _Unwind_Reason_Code trace_frame(struct _Unwind_Context *ctx, void *ptr) {
  guest_frame *frame = ptr;
  if (frame->sp) {
    frame->sp = _Unwind_GetCFA(ctx);
#if defined(__aarch64__)
    frame->fp = _Unwind_GetGR(ctx, 29);
#else
    frame->fp = _Unwind_GetGR(ctx, 6);
#endif
    return _URC_END_OF_STACK;
  }
  if (_Unwind_GetRegionStart(ctx) == (uintptr_t)wasmoon_jit_get_hostcall_ptr())
    frame->sp = 1;
  return _URC_NO_REASON;
}
static guest_frame hostcall_caller(void) {
  guest_frame frame = {0};
  _Unwind_Backtrace(trace_frame, &frame);
  return frame;
}
#endif

MOONBIT_FFI_EXPORT int32_t moonrun_guest_return_pcs(int32_t slots, int64_t *pcs, int32_t capacity) {
  uintptr_t low, high;
  if (capacity <= 0 || slots < 0 ||
      !wasmoon_native_fiber_stack_bounds(&low, &high, NULL, NULL)) return 0;
  guest_frame frame = hostcall_caller();
  // Both targets save the return PC just above the aligned argument vector
  // and one saved register or padding slot.
  size_t bytes = (((size_t)slots * 8 + 15) & ~(size_t)15) + 16;
  if (frame.sp < low || frame.sp >= high || bytes > high - frame.sp) return 0;
  uintptr_t sp = frame.sp + bytes;
  memcpy(pcs, (void *)(sp - 8), 8);
  uintptr_t fp = frame.fp;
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
