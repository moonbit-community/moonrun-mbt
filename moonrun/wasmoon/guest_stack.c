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
extern int jit_owns_pc(jit_context_t *, uintptr_t);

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
  DWORD64 base = 0;
  PRUNTIME_FUNCTION fn = RtlLookupFunctionEntry((DWORD64)addr, &base, NULL);
  return fn ? (uintptr_t)(base + fn->BeginAddress) : addr;
}

static uintptr_t primary_function_start(DWORD64 base, PRUNTIME_FUNCTION fn) {
  for (int depth = 0; fn && depth < 8; depth++) {
    if (fn->UnwindData & 1) {
      fn = (PRUNTIME_FUNCTION)(uintptr_t)(base + (fn->UnwindData & ~(DWORD)1));
      continue;
    }
    const uint8_t *info = (const uint8_t *)(uintptr_t)(base + fn->UnwindData);
    uint8_t flags = (uint8_t)(info[0] >> 3);
    if (!(flags & UNW_FLAG_CHAININFO)) break;
    size_t aligned_codes = ((size_t)info[2] + 1) & ~(size_t)1;
    fn = (PRUNTIME_FUNCTION)(const void *)(info + 4 + aligned_codes * 2);
  }
  return fn ? (uintptr_t)(base + fn->BeginAddress) : 0;
}

static int valid_guest_frame(
    jit_context_t *jit,
    guest_frame frame,
    uintptr_t low,
    uintptr_t high,
    size_t bytes
) {
  if (!jit || frame.sp < low || frame.sp >= high || bytes > high - frame.sp)
    return 0;
  uintptr_t pc = 0;
  memcpy(&pc, (const void *)(frame.sp + bytes - 8), sizeof(pc));
  return pc > 0 && jit_owns_pc(jit, pc - 1);
}

static int is_trampoline_return_site(uintptr_t pc) {
  if (pc <= 3) return 0;
  MEMORY_BASIC_INFORMATION region;
  const uint8_t *site = (const uint8_t *)(pc - 3);
  if (!VirtualQuery(site, &region, sizeof(region)) ||
      region.State != MEM_COMMIT || (region.Protect & PAGE_GUARD))
    return 0;
  DWORD protect = region.Protect & 0xFF;
  if (protect != PAGE_EXECUTE && protect != PAGE_EXECUTE_READ &&
      protect != PAGE_EXECUTE_READWRITE && protect != PAGE_EXECUTE_WRITECOPY)
    return 0;
  uintptr_t region_end = (uintptr_t)region.BaseAddress + region.RegionSize;
  if (pc > region_end) return 0;
  // build_x64_hostcall_import_trampoline calls the C bridge via `call *%r11`.
  return site[0] == 0x41 && site[1] == 0xFF && site[2] == 0xD3;
}

static int valid_guest_fp(
    jit_context_t *jit,
    uintptr_t fp,
    uintptr_t guest_sp,
    uintptr_t high
) {
  if (fp < guest_sp || fp >= high || (fp & 0xF) != 0 ||
      high - fp < 2 * sizeof(uintptr_t))
    return 0;
  uintptr_t record[2];
  memcpy(record, (const void *)fp, sizeof(record));
  if (!record[1]) return 0;
  if (record[0] <= fp || record[0] >= high || (record[0] & 0xF) != 0) return 0;
  return jit && jit_owns_pc(jit, record[1] - 1);
}

static uintptr_t resolve_windows_guest_fp(
    jit_context_t *jit,
    uintptr_t target,
    uintptr_t sp,
    uintptr_t candidate_fp,
    uintptr_t low,
    uintptr_t high,
    size_t bytes
) {
  uintptr_t guest_sp = sp + bytes;
  if (valid_guest_fp(jit, candidate_fp, guest_sp, high)) return candidate_fp;
  if (target && sp >= low + 16 && ((const uint8_t *)target)[0] == 0x55) {
    uintptr_t pushed_fp = 0;
    memcpy(&pushed_fp, (const void *)(sp - 16), sizeof(pushed_fp));
    if (valid_guest_fp(jit, pushed_fp, guest_sp, high)) return pushed_fp;
  }
  uintptr_t fp_start = (guest_sp + 15) & ~(uintptr_t)15;
  for (uintptr_t fp = fp_start;
       fp < high && high - fp >= 2 * sizeof(uintptr_t);
       fp += 16) {
    if (valid_guest_fp(jit, fp, guest_sp, high)) return fp;
  }
  return 0;
}

static guest_frame scan_windows_fiber_stack(
    jit_context_t *jit,
    uintptr_t target,
    uintptr_t initial_rsp,
    uintptr_t initial_rbp,
    uintptr_t low,
    uintptr_t high,
    size_t bytes
) {
  if (!jit || high <= low || bytes > high - low) return (guest_frame){0};
  uintptr_t start = (initial_rsp >= low && initial_rsp < high) ? initial_rsp : low;
  start = (start + 7) & ~(uintptr_t)7;
  if (start < low + 16) start = (low + 16 + 7) & ~(uintptr_t)7;
  uintptr_t limit = high - bytes;
  for (uintptr_t sp = start; sp <= limit; sp += 8) {
    guest_frame candidate = {sp, 0};
    if (!valid_guest_frame(jit, candidate, low, high, bytes)) continue;
    uintptr_t tramp_pc = 0;
    memcpy(&tramp_pc, (const void *)(sp - 8), sizeof(tramp_pc));
    if (!is_trampoline_return_site(tramp_pc)) continue;
    candidate.fp = resolve_windows_guest_fp(
        jit, target, sp, initial_rbp, low, high, bytes
    );
    return candidate;
  }
  return (guest_frame){0};
}

static guest_frame hostcall_caller(
    jit_context_t *jit,
    uintptr_t low,
    uintptr_t high,
    size_t bytes
) {
  uintptr_t target = unwrap_windows_thunk((uintptr_t)wasmoon_jit_get_hostcall_ptr());
  CONTEXT ctx;
  memset(&ctx, 0, sizeof(ctx));
  RtlCaptureContext(&ctx);
  uintptr_t initial_rsp = (uintptr_t)ctx.Rsp;
  uintptr_t initial_rbp = (uintptr_t)ctx.Rbp;
  for (int i = 0; i < 128; i++) {
    DWORD64 base = 0;
    DWORD64 pc = i ? ctx.Rip - 1 : ctx.Rip;
    PRUNTIME_FUNCTION fn = RtlLookupFunctionEntry(pc, &base, NULL);
    if (!fn) {
      if (i > 0) {
        guest_frame candidate = {(uintptr_t)ctx.Rsp, (uintptr_t)ctx.Rbp};
        if (valid_guest_frame(jit, candidate, low, high, bytes)) {
          candidate.fp = resolve_windows_guest_fp(
              jit, target, candidate.sp, candidate.fp, low, high, bytes
          );
          return candidate;
        }
      }
      break;
    }
    uintptr_t start = (uintptr_t)(base + fn->BeginAddress);
    uintptr_t end = (uintptr_t)(base + fn->EndAddress);
    int bridge = start == target || primary_function_start(base, fn) == target ||
                 (target >= start && target < end);
    PVOID data = NULL;
    DWORD64 frame = 0;
    RtlVirtualUnwind(UNW_FLAG_NHANDLER, base, pc, fn, &ctx, &data, &frame, NULL);
    if (bridge) {
      guest_frame candidate = {(uintptr_t)ctx.Rsp, (uintptr_t)ctx.Rbp};
      if (valid_guest_frame(jit, candidate, low, high, bytes)) {
        candidate.fp = resolve_windows_guest_fp(
            jit, target, candidate.sp, candidate.fp, low, high, bytes
        );
        return candidate;
      }
    }
  }
  return scan_windows_fiber_stack(
      jit, target, initial_rsp, initial_rbp, low, high, bytes
  );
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
  // Both targets save the return PC just above the aligned argument vector
  // and one saved register or padding slot.
  size_t bytes = (((size_t)slots * 8 + 15) & ~(size_t)15) + 16;
#if defined(_WIN32)
  NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
  if (tib && (uintptr_t)tib->StackBase == high &&
      (uintptr_t)tib->StackLimit < low) {
    low = (uintptr_t)tib->StackLimit;
  }
  guest_frame frame =
      hostcall_caller(get_current_jit_context(), low, high, bytes);
#else
  guest_frame frame = hostcall_caller();
#endif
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
