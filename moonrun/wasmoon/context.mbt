///|
/// Wasmoon-owned values and continuation state for one run.
struct Context {
  runtime : @state.Runtime
  values : Array[HostValue]
  poll : () -> Unit raise
  mut exit_code : Int32?
  mut wasi_scratch : @vm.Memory?
  mut wasi_root : Int32?
  mut wasi_context : @wasi.WasiContext?
  mut ffi_memory : @vm.Memory?
  mut host_exception_tag : Int32?
  filesystem_results : @filesystem.OperationResults
  mut guest_tag : Int32?
  throw_stacks : Map[Int64, String]
  mut no_stack_trace : Bool
  mut trace_module : @jit.JITModule?
  sanitizer_objects : Map[UInt32, (UInt32, String)]
  source_map : @source_map.SourceMap?
}

///|
pub fn Context::Context(
  runtime : @state.Runtime,
  poll~ : () -> Unit raise = () => (),
  source_map~ : @source_map.SourceMap? = None,
) -> Context {
  {
    runtime,
    source_map,
    poll,
    values: [],
    exit_code: None,
    wasi_context: None,
    wasi_root: None,
    wasi_scratch: None,
    ffi_memory: None,
    host_exception_tag: None,
    guest_tag: None,
    throw_stacks: Map([]),
    no_stack_trace: false,
    trace_module: None,
    filesystem_results: @filesystem.OperationResults(),
    sanitizer_objects: Map([]),
  }
}

///|
pub fn Context::close(self : Context) -> Unit {
  if self.wasi_context is Some(context) {
    let descriptors = context.open_files.keys().collect()
    for fd in descriptors {
      ignore(context.close_fd(fd))
    }
  }
  if self.wasi_root is Some(fd) {
    ignore(@wasi.native_close(fd))
    self.wasi_root = None
  }
  if self.wasi_scratch is Some(memory) {
    memory.close()
    self.wasi_scratch = None
  }
  self.values.clear()
}

///|
fn Context::progress(self : Context) -> Unit raise {
  (self.poll)()
  self.runtime.process.pump()
  self.runtime.async_host.refresh()
}
