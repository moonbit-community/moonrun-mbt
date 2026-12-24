///|
fn Context::register(
  self : Context,
  linker : @vm.Linker,
  validated : @validator.ValidatedModule,
) -> @vm.Imports raise {
  let module_imports = validated.imports()
  let module_types = validated.types()
  let store = linker.get_store()
  let host_exception_tag = store.alloc_tag({ params: [ExternRef], results: [], })
  self.host_exception_tag = Some(host_exception_tag)
  let imports = @vm.Imports(store)
  // A catch_ref can keep an earlier exception alive across other throws.
  // Record its native identity before the pending throw enters guest code.
  let guest_tag = store.alloc_tag({ params: [], results: [], })
  self.guest_tag = Some(guest_tag)
  imports.add_tag("exception", "tag", guest_tag)
  imports.add_func(
    "exception",
    "throw",
    store.alloc_throwing_host_func_with_caller(
      (_, _) => {
        guard self.trace_module is Some(jit) else { raise @vm.TypeMismatch }
        let stack = self.guest_stack(0)
        jit.throw_store_exception_values(guest_tag, [])
        if !stack.is_empty() {
          self.throw_stacks[capture_pending_exception()] = stack
        }
        []
      },
      func_type={ params: [], results: [], },
    ),
  )
  if module_imports.any(entry => entry.mod_name == "wasi_snapshot_preview1") {
    let builder = @wasi.WasiContextBuilder()
      .args(self.runtime.args)
      .inherit_stdio()
      .preopen_dir(self.runtime.cwd, ".")
    for key, value in self.runtime.env {
      builder.env(@sys.native_display(key), @sys.native_display(value))
      |> ignore
    }
    if self.runtime.stdio.stdin is Some(read) {
      builder.stdin(read) |> ignore
    }
    if self.runtime.stdio.stdout is Some(write) {
      builder.stdout(write) |> ignore
    }
    if self.runtime.stdio.stderr is Some(write) {
      builder.stderr(write) |> ignore
    }
    let context = builder.build()
    self.wasi_context = Some(context)
    guard context.get_file(3) is Some(root) else {
      raise @vm.LinkErrorDetail("failed to open WASI preopen directory")
    }
    if self.runtime.policy is Some(_) {
      self.wasi_root = @wasi.native_dup(root.native_fd)
      guard self.wasi_root is Some(_) else {
        raise @vm.LinkErrorDetail("cannot retain WASI preopen")
      }
    }
    @wasi.register_wasi(linker, context)
  }
  let registered : Set[(String, String)] = Set([])
  for entry in module_imports {
    let module_name = entry.mod_name
    let name = entry.name
    if module_name == "exception" ||
      module_name == "wasi_snapshot_preview1" ||
      registered.contains((module_name, name)) {
      continue
    }
    registered.insert((module_name, name))
    match (module_name, name, entry.desc) {
      ("_", literal, Global(_)) =>
        linker.add_global(
          module_name,
          name,
          @vm.GlobalInstance(
            { value_type: RefExtern, mutable: false, },
            self.put(Text(literal)),
          ),
        )
      ("ffi-bytes", "memory", Memory(_)) => {
        let memory = @vm.Memory::Memory(1, None)
        self.ffi_memory = Some(memory)
        linker.add_memory(module_name, name, memory)
      }
      (_, _, Func(type_index)) => {
        guard module_types[type_index].composite is Func(actual) else {
          raise @vm.TypeMismatch
        }
        let compatible = if module_name == "wasm:js-string" {
          js_string_signature(name, module_types, actual)
        } else if module_name == "ffi-bytes" {
          ffi_bytes_signature(name, actual)
        } else if import_signature(module_name, name) is Some(expected) {
          let params : ReadOnlyArray[@wasm.ValueType] = actual.params.map(ty => {
            if ty is RefExtern {
              ExternRef
            } else {
              ty
            }
          })
          params == expected.params && actual.results == expected.results
        } else {
          raise @vm.UnknownImport(module_name, name)
        }
        guard compatible else {
          raise @vm.LinkErrorDetail(
            "incompatible entry type for \{module_name}.\{name}",
          )
        }
        // Resolve the concrete host import implementation once at link time.
        let family = if module_name == "moonbitlang/async" {
          async_import_spec(name).map(spec => spec.0)
        } else {
          None
        }
        let handler = match family {
          Some(family) => self.bind_async_import(name, family)
          None => self.bind_import(module_name, name, actual)
        }
        let address = if module_name == "wasm:js-string" {
          store.alloc_host_func_with_caller(
            (caller, args) => {
              try {
                self.progress()
                handler(caller, args)
              } catch {
                error => raise import_error(error)
              }
            },
            func_type=actual,
          )
        } else {
          store.alloc_throwing_host_func_with_caller(
            (caller, args) => {
              // Polling, cancellation and termination stay outside guest catches.
              self.progress()
              handler(caller, args) catch {
                error => {
                  let error = match (family, import_error(error)) {
                    (Some(_), @vm.OutOfBoundsMemoryAccess) =>
                      @vm.AsyncHostError("\{module_name}.\{name} failed: Fault")
                    (Some(Buffer), @vm.TypeMismatch) =>
                      @vm.AsyncHostError("\{module_name}.\{name} failed: Badf")
                    (_, error) => error
                  }
                  // ABI validation and operation errors throw like the Rust
                  // runner's host bindings. Engine resource failures and
                  // process exit are not converted to exceptions.
                  guard error
                    is (@vm.TypeMismatch
                    | @vm.OutOfBoundsMemoryAccess
                    | @vm.OutOfBoundsArrayAccess
                    | @vm.LinkErrorDetail(_)
                    | @vm.AsyncHostError(_)) else {
                    raise error
                  }
                  let payload = store.root_raw_value(self.put(HostError(error)))
                  defer payload.close()
                  let exception = store.guest_exception(host_exception_tag, [
                    payload,
                  ])
                  defer exception.close()
                  exception.throw_into_guest()
                }
              }
            },
            func_type=actual,
          )
        }
        imports.add_func(module_name, name, address)
      }
      _ => raise @vm.UnknownImport(module_name, name)
    }
  }
  let registered_imports = linker.build_imports()
  for entry in module_imports {
    let value = if entry.mod_name == "wasi_snapshot_preview1" &&
      (entry.name == "fd_read" || entry.name == "fd_write") &&
      self.wasi_context is Some(context) {
      @vm.ExternVal::Func(
        linker
        .get_store()
        .alloc_host_func_with_caller(
          (caller, args) => {
            if entry.name == "fd_read" {
              self.wasi_read(context, caller, args) catch {
                error => raise import_error(error)
              }
            } else {
              self.wasi_write(context, caller, args) catch {
                error => raise import_error(error)
              }
            }
          },
          func_type={ params: [I32, I32, I32, I32], results: [I32], },
        ),
      )
    } else if entry.mod_name == "wasi_snapshot_preview1" &&
      self.runtime.policy is Some(policy) &&
      self.wasi_context is Some(context) &&
      (
        entry.name.has_prefix("path_") ||
        entry.name
        is ("fd_readdir" | "fd_filestat_get" | "fd_filestat_set_times")
      ) {
      guard registered_imports.resolve(entry.mod_name, entry.name)
        is Some(Func(address)) &&
        store.get_func_inst(address) is HostFunc(original) else {
        raise @vm.UnknownImport(entry.mod_name, entry.name)
      }
      @vm.ExternVal::Func(
        store.alloc_host_func_with_caller(
          (caller, args) => {
            try {
              if entry.name.has_prefix("path_") {
                return [
                  I32(
                    self.wasi_path_call(
                      policy,
                      context,
                      guest_memory(caller),
                      entry.name,
                      args,
                    ),
                  ),
                ]
              }
              if context.get_file(i32(args[0])) is Some(file) &&
                file.file_type is Directory {
                let dir = self.wasi_directory(file)
                let write = entry.name == "fd_filestat_set_times"
                self.wasi_authorize(policy, dir, dir, read=!write, write~)
              }
              original(caller, args)
            } catch {
              WasiFailure(code) => [I32(code)]
              error => raise import_error(error)
            }
          },
          func_type=store.get_func_type(address),
        ),
      )
    } else {
      imports
      .resolve(entry.mod_name, entry.name)
      .unwrap_or_else(() => {
        guard registered_imports.resolve(entry.mod_name, entry.name)
          is Some(value) else {
          raise @vm.UnknownImport(entry.mod_name, entry.name)
        }
        value
      })
    }
    match value {
      Func(address) => imports.add_func(entry.mod_name, entry.name, address)
      Memory(address) => imports.add_memory(entry.mod_name, entry.name, address)
      Global(address) => imports.add_global(entry.mod_name, entry.name, address)
      Table(address) => imports.add_table(entry.mod_name, entry.name, address)
      Tag(address) => imports.add_tag(entry.mod_name, entry.name, address)
    }
  }
  imports
}

///|
fn import_signature(module_name : String, name : String) -> @wasm.FuncType? {
  if module_name == "moonbitlang/async" {
    return async_import_spec(name).map(spec => spec.1)
  }
  if module_name == "moonbitlang/sqlite" {
    return sqlite_signature(name)
  }
  let (params, results) : (
    ReadOnlyArray[@wasm.ValueType],
    ReadOnlyArray[@wasm.ValueType],
  ) = match (module_name, name) {
    (
      "moonbitlang/core",
      "env/current_exe"
      | "env/current_exe_dir"
      | "env/current_dir",
    ) => ([], [I64])
    ("moonbitlang/core", "env/get_env_var") => ([I32, I32], [I64])
    ("moonbitlang/core", "env/set_env_var") => ([I32, I32, I32, I32], [I32])
    ("moonbitlang/core", "env/unset_env_var") => ([I32, I32], [I32])
    ("moonbitlang/core", "time/windows/get_dynamic_time_zone_information") =>
      ([I32], [I32])
    (
      "moonbitlang/core",
      "time/windows/get_time_zone_metadata"
      | "time/windows/get_time_zone_information_for_year",
    ) => ([I64, I32, I32], [I32])
    (
      "moonbitlang/core",
      "time/windows/get_current_time_zone_rule"
      | "time/windows/get_dynamic_time_zone_information_effective_years",
    ) => ([I64, I32], [I32])
    ("moonbitlang/core", "time/windows/free_time_zone") => ([I64], [I32])
    ("moonbit:ffi/memory-sanitizer", name) =>
      match name {
        "register-object-alloc" => ([I32, I32], [])
        "register-object-free" => ([I32], [])
        "object-is-valid" => ([I32], [I32])
        _ => return None
      }
    ("ffi-bytes", name) =>
      match name {
        "new" => ([I32], [ExternRef])
        "from_memory" => ([I32, I32], [ExternRef])
        "get" => ([ExternRef, I32], [I32])
        "set" => ([ExternRef, I32, I32], [])
        "length" => ([ExternRef], [I32])
        "equals" => ([ExternRef, ExternRef], [I32])
        "copy" => ([ExternRef, I32, ExternRef, I32, I32], [])
        "fill" => ([ExternRef, I32, I32, I32], [])
        "asString" => ([ExternRef, I32, I32], [ExternRef])
        _ => return None
      }
    ("spectest", "print_char") | ("moonbit", "string_to_js_string") =>
      ([I32], [])
    ("console", "log") => ([ExternRef], [])
    ("__moonbit_sys_unstable", "exit") => ([I32], [])
    ("__moonbit_sys_unstable", "is_windows") => ([], [I32])
    ("__moonbit_io_unstable", "write_char") => ([I32, I32], [])
    ("__moonbit_io_unstable", "flush") => ([I32], [])
    ("__moonbit_io_unstable", "read_char") | ("spectest", "read_char") =>
      ([], [I32])
    ("__moonbit_io_unstable", "read_bytes_from_stdin") => ([], [ExternRef])
    ("__moonbit_time_unstable", "now") => ([], [I64])
    ("__moonbit_time_unstable", "instant_now") => ([], [ExternRef])
    ("__moonbit_time_unstable", "instant_elapsed_as_secs_f64") =>
      ([ExternRef], [F64])
    ("__moonbit_fs_unstable", name) =>
      match name {
        "begin_create_string"
        | "begin_create_byte_array"
        | "args_get"
        | "get_env_vars"
        | "current_dir"
        | "get_file_content"
        | "get_dir_files"
        | "get_error_message" => ([], [ExternRef])
        "string_append_char" | "byte_array_append_byte" =>
          ([ExternRef, I32], [])
        "finish_create_string"
        | "finish_create_byte_array"
        | "begin_read_string"
        | "begin_read_byte_array"
        | "begin_read_string_array"
        | "string_array_read_string"
        | "env_get_var"
        | "get_env_var"
        | "read_file_to_string"
        | "read_dir" => ([ExternRef], [ExternRef])
        "finish_read_string"
        | "finish_read_byte_array"
        | "finish_read_string_array"
        | "unset_env_var"
        | "create_dir"
        | "remove_file"
        | "remove_dir" => ([ExternRef], [])
        "string_read_char"
        | "byte_array_read_byte"
        | "array_len"
        | "jsvalue_is_string"
        | "get_env_var_exists"
        | "is_file"
        | "is_dir"
        | "path_exists"
        | "read_file_to_bytes_new"
        | "create_dir_new"
        | "read_dir_new"
        | "is_file_new"
        | "is_dir_new"
        | "remove_file_new"
        | "remove_dir_new" => ([ExternRef], [I32])
        "array_get" => ([ExternRef, I32], [ExternRef])
        "set_env_var" | "write_string_to_file" | "write_bytes_to_file" =>
          ([ExternRef, ExternRef], [])
        "write_bytes_to_file_new" => ([ExternRef, ExternRef], [I32])
        _ => return None
      }
    _ => return None
  }
  Some({ params, results, })
}

///|
fn Context::bind_import(
  self : Context,
  module_name : String,
  name : String,
  actual : @wasm.FuncType,
) -> ((@vm.Caller, Array[@wasm.Value]) -> Array[@wasm.Value] raise) raise {
  let drop_results = actual.results.is_empty()
  match (module_name, name) {
    ("moonbitlang/sqlite", _) =>
      (caller, args) => {
        self.sqlite_import(caller, name, args) catch {
          @sqlite.InvalidHandle =>
            raise @vm.LinkErrorDetail(
              "moonbitlang/sqlite.\{name} failed: InvalidHandle",
            )
          @sqlite.Fault | @vm.TypeMismatch | @vm.OutOfBoundsMemoryAccess =>
            raise @vm.LinkErrorDetail(
              "moonbitlang/sqlite.\{name} failed: Fault",
            )
          @sqlite.Overflow =>
            raise @vm.LinkErrorDetail(
              "moonbitlang/sqlite.\{name} failed: Overflow",
            )
          error => raise error
        }
      }
    ("moonbitlang/core", "env/current_exe" | "env/current_exe_dir") => {
      let is_dir = name == "env/current_exe_dir"
      (_, _) => {
        guard self.runtime.executable is Some(path) else {
          self.runtime.async_host.async_errno = if @sys.platform is Windows {
            87
          } else {
            22
          }
          return [I64(self.runtime.handles.null_handle)]
        }
        let path = if is_dir {
          @path.Path(path).dirname().to_string()
        } else {
          path
        }
        let bytes = @sys.native_bytes(path + "\u0000")
        let handle = self.runtime.handles.allocate()
        self.runtime.async_host.buffers[handle] = bytes.to_fixedarray()
        [I64(handle)]
      }
    }
    ("moonbitlang/core", name) if name.has_prefix("env/") =>
      (caller, args) => self.core_environment(caller, name, args)
    ("moonbitlang/core", name) =>
      (caller, args) => self.windows_time(caller, name, args)
    ("moonbit:ffi/memory-sanitizer", _) =>
      (_, args) => self.memory_sanitizer(name, args)
    ("spectest", "print_char") | ("moonbit", "string_to_js_string") =>
      (_, args) => {
        self.runtime.stdio.print_unit(i32(args[0]))
        []
      }
    ("console", "log") =>
      (_, args) => {
        let bytes = @utf8.encode(self.text(args[0]) + "\n")
        self.runtime.stdio.output(1, bytes)
        []
      }
    ("__moonbit_sys_unstable", "exit") =>
      (_, args) => {
        let code = i32(args[0])
        self.exit_code = Some(code)
        raise @vm.HostExit(code)
      }
    ("__moonbit_sys_unstable", "is_windows") => {
      let is_win = if @path.sep == '\\' { 1 } else { 0 }
      (_, _) => [I32(is_win)]
    }
    ("__moonbit_io_unstable", "write_char") =>
      (_, args) => {
        let code = i32(args[1])
        guard code >= 0 &&
          code <= 0x10FFFF &&
          !(code >= 0xD800 && code <= 0xDFFF) else {
          raise @vm.TypeMismatch
        }
        let fd = i32(args[0])
        if fd == 1 || fd == 2 {
          self.runtime.stdio.write_char(fd, code)
        }
        []
      }
    ("__moonbit_io_unstable", "flush") =>
      (_, args) => {
        if i32(args[0]) == 1 {
          self.runtime.stdio.flush_stdout()
        }
        []
      }
    ("__moonbit_io_unstable", "read_char") | ("spectest", "read_char") =>
      (_, _) => {
        [
          I32(
            self.runtime.stdio.read_char() catch {
              @sys.OSError(_, ..) => -1
              error => raise error
            },
          ),
        ]
      }
    ("__moonbit_io_unstable", "read_bytes_from_stdin") =>
      (_, _) => [self.put(Bytes(self.runtime.stdio.read_all().to_fixedarray()))]
    ("__moonbit_time_unstable", "now") =>
      (_, _) => [I64(@env.now().reinterpret_as_int64())]
    ("__moonbit_time_unstable", "instant_now") =>
      (_, _) => [self.put(Instant(@wasi.native_clock_gettime_monotonic()))]
    ("__moonbit_time_unstable", "instant_elapsed_as_secs_f64") =>
      (_, args) => {
        guard self.get(args[0]) is Instant(start) else {
          raise @vm.TypeMismatch
        }
        [
          F64(
            (@wasi.native_clock_gettime_monotonic() - start).to_double() /
            1000000000.0,
          ),
        ]
      }
    ("ffi-bytes", _) => self.bind_ffi_bytes(name, drop_results)
    ("wasm:js-string", _) => self.bind_js_string(name)
    ("__moonbit_fs_unstable", _) => (_, args) => self.filesystem(name, args)
    _ => raise @vm.UnknownImport(module_name, name)
  }
}

///|
fn import_error(error : Error) -> @vm.RuntimeError {
  match error {
    @sys.Invalid => @vm.TypeMismatch
    @sys.Bounds => @vm.OutOfBoundsMemoryAccess
    @sys.Operation(message) => @vm.LinkErrorDetail(message)
    error =>
      @vm.RuntimeError::from_error(error).unwrap_or_else(() => {
        @vm.AsyncHostError("\{error}")
      })
  }
}
