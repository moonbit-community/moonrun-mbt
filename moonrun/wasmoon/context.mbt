///|
/// Wasmoon-owned values and continuation state for one run.
pub struct Context {
  priv runtime : @state.Runtime
  priv values : Array[HostValue]
  priv poll : () -> Unit raise
  priv mut exit_code : Int32?
  priv mut wasi_scratch : @vm.Memory?
  priv mut wasi_root : Int32?
  priv mut wasi_context : @wasi.WasiContext?
  priv mut ffi_memory : @vm.Memory?
  priv mut host_exception_tag : Int32?
  priv filesystem_results : @filesystem.OperationResults
  priv mut guest_tag : Int32?
  priv throw_stacks : Map[Int64, String]
  priv mut no_stack_trace : Bool
  priv mut trace_module : (@jit.JITModule, @compiler.LoadedArtifact)?
  priv frame_sizes : Map[Int32, Int32]
  priv sanitizer_objects : Map[UInt32, (UInt32, String)]
  priv source_map : @source_map.SourceMap?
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
    frame_sizes: Map([]),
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
