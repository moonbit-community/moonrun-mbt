///|
fn program_basename(command : String) -> String {
  let program = if @sys.platform is Windows {
    let output = StringBuilder()
    let mut quoted = false
    for c in command {
      if c == '"' {
        quoted = !quoted
      } else if !quoted && c is (' ' | '\t') {
        break
      } else {
        output.write_char(c)
      }
    }
    ascii_lower(output.to_string())
  } else {
    command
  }
  @path.Path(program).basename().to_owned()
}

///|
pub fn invokes_moonx(command : String) -> Bool {
  program_basename(command) is ("moonx" | "moonx.exe")
}

///|
pub fn invokes_policy_recipient(command : String) -> Bool {
  program_basename(command)
  is ("moonx" | "moonx.exe" | "moonrun" | "moonrun.exe")
}

///|
/// Consume an inherited native policy descriptor. The caller transfers ownership
/// of this descriptor and must remove its environment marker before provisioning
/// the guest environment. Invalid transfers fail without running the guest.
pub fn Policy::from_inherited_handle(token : String) -> Policy raise {
  let token = @string.parse_uint64(token)
  let fd = @sys.adopt_policy_fd(token)
  if fd == @sys.invalid_native_fd() {
    @sys.check_errno("inherited policy handle")
  }
  defer ignore(@sys.close_guest_pipe(fd))
  let result = @native_jobs.run_native_job(ReadPolicy, "", fd, 0, 0, false)
  if result.ret < 0 {
    raise @sys.OSError(result.errno, context="inherited policy read")
  }
  Policy::from_inherited_json(@utf8.decode(result.data))
}
