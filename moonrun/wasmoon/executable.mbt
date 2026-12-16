///|
pub fn Context::execute(
  self : Context,
  linker : @vm.Linker,
  code : @wasm.Module,
  bytes : Bytes,
  selection : Array[(String, Array[(UInt32, UInt32)])]?,
  stack_size~ : Int64 = 16L * 1024L * 1024L,
  no_stack_trace~ : Bool = false,
) -> @termination.RunOutcome raise {
  self.execute_module(
    linker,
    code,
    None,
    Raw(bytes),
    selection,
    stack_size,
    no_stack_trace,
  )
}

///|
/// Run a binary whose decoded instruction positions and validation evidence
/// were retained together at load time.
pub fn Context::execute_validated(
  self : Context,
  linker : @vm.Linker,
  input : ValidatedProgram,
  selection : Array[(String, Array[(UInt32, UInt32)])]?,
  stack_size~ : Int64 = 16L * 1024L * 1024L,
  no_stack_trace~ : Bool = false,
) -> @termination.RunOutcome raise {
  self.execute_module(
    linker,
    input.validated.snapshot(),
    Some(input.validated),
    input.jit,
    selection,
    stack_size,
    no_stack_trace,
  )
}

///|
priv enum JITInput {
  Raw(Bytes)
  Validated(@compiler.ValidatedJITInput, closed_table~ : Bool)
  Prepared(@compiler.LoadedArtifact)
}

///|
fn Context::execute_module(
  self : Context,
  linker : @vm.Linker,
  code : @wasm.Module,
  validated : @validator.ValidatedModule?,
  input : JITInput,
  selection : Array[(String, Array[(UInt32, UInt32)])]?,
  stack_size : Int64,
  no_stack_trace : Bool,
) -> @termination.RunOutcome raise {
  let imports = self.register(linker, code)
  let store = linker.get_store()
  let instance = match validated {
    None =>
      @executor.instantiate_module_with_imports_unstarted(store, code, imports)
    Some(accepted) =>
      @executor.instantiate_validated_module_with_imports_unstarted(
        store, accepted, imports,
      )
  }
  let (jit, loaded) = prepare_jit(code, input, store, instance, stack_size)
  defer jit.close()
  self.no_stack_trace = no_stack_trace
  self.trace_module = Some((jit.jit_module, loaded))
  defer {
    self.trace_module = None
  }
  jit.install_hostcall_dispatcher(store, instance)
  let outcome : @termination.RunOutcome = try {
    if code.start is Some(index) {
      self.call(jit, store, instance, index, []) |> ignore
    }
    match selection {
      Some(selection) =>
        self.run_tests(jit, store, instance, selection, no_stack_trace)
      None =>
        for entry in instance.exports {
          if entry.name == "_start" && entry.desc is Func(index) {
            self.call(jit, store, instance, index, []) |> ignore
            break
          }
        }
    }
    Completed
  } catch {
    @vm.HostExit(code) =>
      match self.runtime.async_host.termination_signal {
        Some(signal) => Signaled(signal)
        None => Exited(code)
      }
    error => {
      let exit = match self.exit_code {
        Some(code) => Some(code)
        None =>
          match self.wasi_context {
            Some(context) => context.exit_code
            None => None
          }
      }
      match exit {
        Some(code) => Exited(code)
        None => Trapped(self.format_trap(error, jit, no_stack_trace))
      }
    }
  }
  if outcome is Completed && !self.sanitizer_objects.is_empty() {
    Trapped(self.sanitizer_leak_report())
  } else {
    outcome
  }
}

///|
fn Context::call(
  self : Context,
  jit : @jit_context.JITModuleContext,
  store : @vm.Store,
  instance : @vm.ModuleInstance,
  index : Int32,
  args : Array[@wasm.Value],
) -> Array[@wasm.Value] raise {
  let mut outcome = jit.call_core_func_resumable_with_exception(
    store, instance, index, args,
  ) catch {
    @jit_context.Exit(code) => raise @vm.HostExit(code)
    @jit_context.HostInvocation(error) => raise error
    error => raise error
  }
  for ;; {
    match outcome {
      Returned(values) => return values
      Thrown(exception) => {
        defer exception.close()
        guard store.borrow_rooted_value(exception) is ExnRef(index) else {
          raise @vm.UncaughtException
        }
        let exception = store.get_exn(index)
        if Some(exception.tag_addr) == self.guest_tag {
          let reference = store.encode_native_exception(index)
          raise MoonBitPanic(self.throw_stacks.get(reference).unwrap_or(""))
        }
        if Some(exception.tag_addr) == self.host_exception_tag &&
          exception.values is [value] &&
          self.get(value) is HostError(error) {
          raise error
        }
        raise @vm.UncaughtException
      }
      Suspended(reason, continuation) => {
        errdefer continuation.cancel()
        match reason {
          CooperativeYield => self.progress()
          HostCall => raise @vm.UnhandledSuspension
          AtomicWait => {
            self.progress()
            @sys.sleep(1)
          }
        }
        outcome = continuation.continue_execution_with_exception() catch {
          @jit_context.Exit(code) => raise @vm.HostExit(code)
          @jit_context.HostInvocation(error) => raise error
          error => raise error
        }
      }
    }
  }
}
