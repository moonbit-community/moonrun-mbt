///|
// Keep the validation evidence paired with code for the same binary. Imports,
// memory, tables and globals are always bound afresh by prepare_jit.
struct ValidatedProgram {
  validated : @validator.ValidatedModule
  jit : JITInput
}

///|
/// Only set `closed_table` if host callbacks cannot mutate private guest tables.
pub fn ValidatedProgram::parse(
  bytes : Bytes,
  closed_table~ : Bool = false,
) -> ValidatedProgram raise {
  let input = @compiler.ValidatedJITInput::parse(bytes)
  { validated: input.validated_module(), jit: Validated(input, closed_table~), }
}

///|
/// Prepare a binary for a store with native NaNs, using a trusted cache.
/// Only set `closed_table` if host callbacks cannot mutate private guest tables.
pub async fn ValidatedProgram::load_or_compile(
  bytes : Bytes,
  cache_dir~ : String,
  closed_table~ : Bool = false,
) -> (ValidatedProgram, Bool) {
  // Wasmoon 0.23's ValidatedJITInput::load_or_compile omits closed_table.
  let (code, instruction_sources) = @parser.parse_module_with_sources(bytes)
  let validated = @validator.ValidatedModule::new(code)
  let result = @compiler.load_or_compile_validated_jit(
    validated,
    source_module=Some(bytes),
    instruction_sources~,
    cache_dir=Some(cache_dir),
    opt_level=2,
    formbt=linear_memory_profile(code),
    closed_table~,
  )
  ({ validated, jit: Prepared(result.loaded), }, result.cache_hit)
}

///|
// Match the instance's memories before linking, including imported memories.
fn linear_memory_profile(code : @wasm.Module) -> Bool {
  (!code.memories.is_empty() || code.imports.any(i => i.desc is Memory(_))) &&
  code.types.all(type_ => type_.composite is Func(_))
}

///|
fn JITInput::load(
  self : JITInput,
  code : @wasm.Module,
  store : @vm.Store,
) -> @compiler.LoadedArtifact raise {
  let artifact = match self {
    Prepared(loaded) => {
      guard !store.nan_canonicalization else {
        raise @vm.LinkErrorDetail("prepared JIT code requires native NaNs")
      }
      return loaded
    }
    Raw(bytes) =>
      @compiler.compile_module(
        bytes,
        opt_level=2,
        formbt=linear_memory_profile(code),
        nan_canonicalization=store.nan_canonicalization,
      )
    Validated(accepted, closed_table~) =>
      accepted.compile(
        opt_level=2,
        formbt=linear_memory_profile(code),
        closed_table~,
        nan_canonicalization=store.nan_canonicalization,
      )
  }
  @compiler.verify_compiled_jit_artifact(artifact)
}

///|
fn prepare_jit(
  code : @wasm.Module,
  input : JITInput,
  store : @vm.Store,
  instance : @vm.ModuleInstance,
  stack_size : Int64,
) -> @jit_context.JITModuleContext raise {
  // Match Wasmoon's compiler: flat function tables use signature IDs; GC and
  // declared subtypes require canonical type IDs for indirect calls.
  let subtype_check = code.types.any(type_ => {
      !type_.supertypes.is_empty() || !(type_.composite is Func(_))
    }) ||
    code.tables.any(table => {
      !(table.type_.elem_type
      is (FuncRef
      | NullFuncRef
      | RefFunc
      | RefFuncTyped(_)
      | RefNullFuncTyped(_)))
    })
  let loaded = input.load(code, store) catch {
    err => raise @vm.LinkErrorDetail(Show::to_string(err))
  }
  let module_ = @jit.JITModule::load_artifact_with_imports(
    loaded,
    @jit_context.build_func_signatures(code),
    @jit_context.build_external_imports_for_jit(code, instance, store),
    function_names=@compiler.build_jit_function_names(code),
  )
  errdefer module_.close()
  guard module_.configure_native_fiber_stack_size(stack_size) else {
    raise @vm.LinkErrorDetail("failed to configure JIT native fibers")
  }
  @jit_context.register_instance_funcrefs_for_jit(module_, instance, store)
  @jit_context.init_jit_memories_from_store(instance, store, module_) |> ignore
  let globals = @jit_context.init_jit_globals_from_store(
    instance, store, module_,
  )
  @jit_context.bind_instance_tables(instance, store, module_)
  @jit_context.init_bulk_segments(code, module_, instance, store)
  @jit_context.JITModuleContext(
    module_,
    globals,
    instance.global_addrs[:],
    instance.table_addrs[:],
    instance.func_addrs[:],
    instance.func_type_indices[:],
    instance.canonical_type_indices[:],
    code.types,
    code.type_rec_groups,
    subtype_check,
  )
}

///|
fn Context::format_trap(
  self : Context,
  error : Error,
  jit : @jit_context.JITModuleContext,
  no_stack_trace : Bool,
) -> String {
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
