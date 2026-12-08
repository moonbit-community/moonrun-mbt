///|
fn Context::core_environment(
  self : Context,
  caller : @vm.Caller,
  name : String,
  args : Array[@wasm.Value],
) -> Array[@wasm.Value] raise {
  let read = name == "env/current_dir" || name == "env/get_env_var"
  let env = self.runtime.env
  let invalid = if @sys.platform is Windows { 87 } else { 22 }
  try {
    let value = if name == "env/current_dir" {
      self.runtime.filesystem.authorize_path(self.runtime.cwd)
      self.runtime.cwd
    } else {
      let key = @sys.native_text(
        guest_bytes(caller, i32(args[0]), i32(args[1])),
      )
      if name == "env/get_env_var" {
        guard @environment.environment_entry(env, key) is Some((_, value)) else {
          raise @sys.OSError(
            if @sys.platform is Windows {
              203
            } else {
              2
            },
            context="environment lookup",
          )
        }
        value
      } else {
        let value = if name == "env/set_env_var" {
          Some(
            @sys.native_text(guest_bytes(caller, i32(args[2]), i32(args[3]))),
          )
        } else {
          None
        }
        return [
          I32(if self.mutate_environment(key, value) { 0 } else { invalid }),
        ]
      }
    }
    let handle = self.runtime.handles.allocate()
    self.runtime.async_host.buffers[handle] = @sys.native_bytes(value).to_fixedarray()
    [I64(handle)]
  } catch {
    error => {
      let code = match error {
        @sys.OSError(code, ..) => code
        @vm.OutOfBoundsMemoryAccess => @sys.fault_errno
        _ => raise error
      }
      if read {
        self.runtime.async_host.async_errno = code
        [I64(self.runtime.handles.null_handle)]
      } else {
        [I32(code)]
      }
    }
  }
}

///|
fn Context::mutate_environment(
  self : Context,
  key : String,
  value : String?,
) -> Bool {
  guard !key.is_empty() &&
    !key.contains_char('=') &&
    !key.contains_char('\u0000') else {
    return false
  }
  let env = self.runtime.env
  if value is Some(value) {
    guard !value.contains_char('\u0000') else { return false }
    @environment.set_environment_entry(env, key, value)
  } else if @environment.environment_entry(env, key) is Some((existing, _)) {
    env.remove(existing)
  }
  self.sync_wasi_environment()
  true
}
