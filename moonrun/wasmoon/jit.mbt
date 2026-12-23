///|
/// Retain the original binary positions for both Nova and promoted code.
struct ValidatedProgram {
  validated : @validator.ValidatedModule
  bytes : Bytes
  sources : Array[Array[@wasm.InstructionSource]]
}

///|
pub fn ValidatedProgram::parse(bytes : Bytes) -> ValidatedProgram raise {
  let (code, sources) = @parser.parse_module_with_sources(bytes)
  { validated: @validator.ValidatedModule::new(code), bytes, sources, }
}

///|
pub fn ValidatedProgram::declares_gc_objects(self : ValidatedProgram) -> Bool {
  self.validated.declares_gc_objects()
}

///|
fn Context::format_trap(
  self : Context,
  error : Error,
  jit : @jit_context.JITModuleContext,
  no_stack_trace : Bool,
) -> String {
  if error is MoonBitPanic(stack) {
    return "Error" + stack
  }
  if error is @vm.AsyncHostError(message) {
    return message
  }
  guard error is @jit_context.Trap(_) &&
    jit.jit_module.get_last_trap_report() is Some(report) else {
    return "\{error}"
  }
  let message = StringBuilder()
  message.write_string(report.message)
  if !no_stack_trace {
    for frame in report.wasm_frames {
      let location = @source_map.format_frame(
        frame.func_name,
        frame.wasm_offset,
        self.source_map,
      )
      let offset = match frame.native_offset {
        Some(offset) => ", JIT +0x\{offset.to_string(radix=16)}"
        None => ""
      }
      message.write_string(
        "\n    \{location} (func \{frame.func_idx}\{offset})",
      )
    }
  }
  message.to_string()
}

///|
priv suberror MoonBitPanic {
  MoonBitPanic(String)
}

///|
extern "C" fn capture_pending_exception() -> Int64 = "moonrun_capture_pending_exception"

///|
#borrow(pcs)
extern "C" fn guest_return_pcs(
  slots : Int32,
  pcs : FixedArray[Int64],
  capacity : Int32,
) -> Int32 = "moonrun_guest_return_pcs"

///|
/// The exception and sanitizer imports use only scalar arguments and no results.
fn Context::guest_stack(
  self : Context,
  slots : Int32,
  allocation~ : Bool = false,
) -> String {
  if self.no_stack_trace && !allocation {
    return ""
  }
  guard self.trace_module is Some(jit) else { return "" }
  let pcs = FixedArray::make(128, 0L)
  let count = guest_return_pcs(slots, pcs, pcs.length())
  let stack = StringBuilder()
  for i in 0..<count {
    // Return addresses point just past the call on both x64 and arm64.
    if jit.find_func_by_pc(pcs[i] - 1L) is Some((index, func, offset)) {
      if allocation {
        stack.write_string(
          "\n    " + @source_map.format_frame(func.name, None, None),
        )
      } else {
        let location = @source_map.format_frame(
          func.name,
          func.wasm_offset(offset),
          self.source_map,
        )
        stack.write_string(
          "\n    \{location} (func \{index}, JIT +0x\{offset.to_string(radix=16)})",
        )
      }
    }
  }
  stack.to_string()
}
