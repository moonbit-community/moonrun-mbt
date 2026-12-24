///|
/// Use Wasmoon's tiered engine budget for returns and loop backedges.
const TIERING_BUDGET : Int32 = 32_000_000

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
  let imports = self.register(linker, input.validated)
  let store = linker.get_store()
  let instance = @executor.instantiate_validated_module_with_imports_unstarted(
    store,
    input.validated,
    imports,
  )
  // Bind before start so the guest stack limit and diagnostics apply to start too.
  let jit = @jit_context.bind_nova(
    store,
    input.validated,
    instance,
    budget=Some(TIERING_BUDGET),
    source_module=Some(input.bytes),
    instruction_sources=input.sources,
  )
  defer jit.close()
  guard jit.jit_module.configure_native_fiber_stack_size(stack_size) else {
    raise @vm.LinkErrorDetail("failed to configure JIT native fibers")
  }
  self.no_stack_trace = no_stack_trace
  self.trace_module = Some(jit.jit_module)
  defer {
    self.trace_module = None
  }
  let outcome : @termination.RunOutcome = try {
    if input.validated.start() is Some(index) {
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
    self.runtime.stdio.flush_stdout()
    Completed
  } catch {
    @vm.HostExit(code) => {
      self.runtime.stdio.flush_stdout() catch {
        _ => ()
      }
      match self.runtime.async_host.termination_signal {
        Some(signal) => Signaled(signal)
        None => Exited(code)
      }
    }
    error => {
      self.runtime.stdio.flush_stdout() catch {
        _ => ()
      }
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
