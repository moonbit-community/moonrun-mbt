///|
/// A validated module. Each run creates fresh guest and host state.
pub struct Module {
  priv input : @wasmoon.ValidatedProgram
  priv name : String
  priv executable : String?
  priv source_map : @source_map.SourceMap?
}

///|
pub fn Module::from_bytes(
  bytes : Bytes,
  name~ : String = "<module>",
) -> Module raise {
  // Each run owns the Store. Built-in imports never write guest tables.
  let input = @wasmoon.ValidatedProgram::parse(bytes, closed_table=true)
  { input, name, executable: None, source_map: None, }
}

///|
pub fn Module::load_file(path : String) -> Module raise {
  let bytes = @sys.read_file(path)
  let input = @wasmoon.ValidatedProgram::parse(bytes, closed_table=true)
  Module::from_file(path, bytes, input)
}

///|
/// Prepare a file using an existing trusted directory for native code.
/// Returns the module and whether Wasmoon reused a cached module artifact.
/// Cache I/O is best effort. Validation and compilation errors still propagate.
pub async fn Module::load_file_cached(
  path : String,
  cache_dir~ : String,
) -> (Module, Bool) {
  let bytes = @sys.read_file(path)
  let (input, hit) = @wasmoon.ValidatedProgram::load_or_compile(
    bytes,
    cache_dir~,
    closed_table=true,
  )
  (Module::from_file(path, bytes, input), hit)
}

///|
fn Module::from_file(
  path : String,
  bytes : Bytes,
  input : @wasmoon.ValidatedProgram,
) -> Module raise {
  {
    input,
    name: path,
    executable: Some(@path.Path(path).resolve().to_string()),
    source_map: @source_map.SourceMap::load(path, bytes),
  }
}

///|
/// Execute with isolated arguments, environment, standard streams and cwd.
/// Blocks the calling thread; no async event loop is required.
/// Callbacks receive exact output bytes, without additional line breaks.
/// `stack_size` is the native guest stack budget in KiB (16 MiB by default).
/// `no_stack_trace` omits guest frames from trap messages.
pub fn Module::run(
  self : Module,
  args~ : Array[String] = [],
  env~ : Map[String, String] = @sys.inherited_environment(),
  cwd~ : String = ".",
  stdin? : () -> Bytes,
  stdout? : (Bytes) -> Unit,
  stderr? : (Bytes) -> Unit,
  test_args? : String,
  control? : RunControl,
  policy? : @policy.Policy,
  stack_size~ : Int64 = 16384L,
  no_stack_trace~ : Bool = false,
) -> @termination.RunOutcome raise {
  guard stack_size > 0L && stack_size <= 9223372036854775807L / 1024L else {
    raise @vm.LinkErrorDetail(
      "stack size must be a positive KiB value that fits in bytes",
    )
  }
  let selection = match test_args {
    Some(text) => Some(parse_test_selection(text))
    None => None
  }
  let linker = @vm.Linker::with_store(@vm.Store::with_c_heap())
  defer linker.close()
  let directory = @sys.realpath(cwd)
  let env = match policy {
    Some(policy) => policy.environment(env)
    None => env
  }
  guard @sys.kind(directory) is Directory else {
    raise @vm.LinkErrorDetail("working directory must be a directory")
  }
  let control = control.unwrap_or_else(() => RunControl())
  guard control.deliver is None else {
    raise @vm.LinkErrorDetail("run control is already attached to a guest")
  }
  let state = @state.Runtime(
    self.name,
    args,
    env,
    directory,
    stdin,
    stdout,
    stderr,
    policy,
    self.executable,
  )
  defer state.close()
  state.async_host.on_subscriptions = control.on_subscriptions
  control.deliver = Some(signal => state.async_host.deliver_signal(signal))
  defer {
    control.deliver = None
    state.async_host.shutting_down = true
    if control.on_subscriptions is Some(notify) {
      notify(Set([]))
    }
    state.async_host.on_subscriptions = None
  }
  let context = @wasmoon.Context(state, source_map=self.source_map, poll=() => {
    if control.poll is Some(poll) &&
      poll() is Some(signal) &&
      !control.send_signal(signal) {
      state.async_host.termination_signal = Some(signal)
      raise @vm.HostExit(128 + signal)
    }
  })
  defer context.close()
  let result = context.execute_validated(
    linker,
    self.input,
    selection,
    stack_size=stack_size * 1024L,
    no_stack_trace~,
  )
  if env.contains("MOONBIT_ASYNC_CHECK_FD_LEAK") &&
    state.leak_summary() is Some(summary) {
    state.stdio.output(
      2,
      @utf8.encode("moonrun Runtime leaked host state: \{summary}\n"),
    )
    Exited(101)
  } else {
    result
  }
}
