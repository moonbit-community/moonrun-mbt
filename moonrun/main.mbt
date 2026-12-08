///|
fn main raise {
  let inherited_policy = if @env.get_env_var("MOONRUN_INHERITED_POLICY")
    is Some(token) {
    @env.unset_env_var("MOONRUN_INHERITED_POLICY")
    Some(@runtime.Policy::from_inherited_handle(token)) catch {
      error => {
        @sys.stderr.write("Error: inherited policy: \{error}\n")
        @env.exit(2)
        return
      }
    }
  } else {
    None
  }
  let args = expand_response_file(@env.args()[1:].to_owned()) catch {
    error => {
      @sys.stderr.write("Error: \{error}\n")
      @env.exit(1)
      return
    }
  }
  if args.is_empty() {
    @sys.stderr.write("Error: a Wasm path is required\n")
    @env.exit(2)
    return
  }
  let mut path = None
  let mut test_args = None
  let mut policy_path = None
  let mut policy_source_dir = None
  let mut stack_size = 16384L
  let mut no_stack_trace = false
  let guest_args = []
  let mut after_separator = false
  for i = 0; i < args.length(); {
    let arg = args[i]
    if after_separator || !guest_args.is_empty() {
      if path is None {
        path = Some(arg)
      } else {
        guest_args.push(arg)
      }
    } else if arg == "--help" || arg == "-h" {
      @sys.stdout.write(
        "Usage: moonrun [OPTIONS] <PATH> [ARGS]...\n\nOptions:\n  @<FILE>            Read initial arguments from a UTF-8 response file\n  --test-args <SELECTION>  Execute MoonBit tests\n  --policy <PATH>    Restrict core/async host access and WASI filesystem access\n  --policy-source-dir <PATH>  Resolve relative policy filesystem roots here\n  --stack-size <KiB>  Guest stack size (default: 16384)\n  --no-stack-trace    Omit guest stack traces\n  -h, --help         Print help\n  -V, --version      Print version\n",
      )
      return
    } else if arg == "--version" || arg == "-V" {
      @sys.stdout.write("moonrun 0.1.0 (Wasmoon)\n")
      return
    } else if arg == "--" {
      after_separator = true
    } else if arg.has_prefix("--policy=") {
      policy_path = Some(arg[9:].to_owned())
    } else if arg.has_prefix("--policy-source-dir=") {
      policy_source_dir = Some(arg[20:].to_owned())
    } else if arg == "--policy" || arg == "--policy-source-dir" {
      guard args.get(i + 1) is Some(value) else {
        @sys.stderr.write("Error: \{arg} requires a value\n")
        @env.exit(2)
        return
      }
      if arg == "--policy" {
        policy_path = Some(value)
      } else {
        policy_source_dir = Some(value)
      }
      continue i + 2
    } else if arg == "--stack-size" || arg.has_prefix("--stack-size=") {
      let (value, next) = if arg == "--stack-size" {
        guard args.get(i + 1) is Some(value) else {
          @sys.stderr.write("Error: --stack-size requires a value\n")
          @env.exit(2)
          return
        }
        (value, i + 2)
      } else {
        (arg[13:].to_owned(), i + 1)
      }
      let parsed = @string.parse_int64(value) catch { _ => 0L }
      guard parsed > 0L && parsed <= 9223372036854775807L / 1024L else {
        @sys.stderr.write(
          "Error: --stack-size must be a positive KiB value that fits in bytes\n",
        )
        @env.exit(2)
        return
      }
      stack_size = parsed
      continue next
    } else if arg.has_prefix("--test-args=") {
      test_args = Some(arg[12:].to_owned())
    } else if arg == "--no-stack-trace" {
      no_stack_trace = true
    } else if arg == "--test-args" {
      guard args.get(i + 1) is Some(value) else {
        @sys.stderr.write("Error: --test-args requires a value\n")
        @env.exit(2)
        return
      }
      test_args = Some(value)
      continue i + 2
    } else if path is None {
      if arg.has_prefix("-") {
        @sys.stderr.write("Error: unknown option \{arg}\n")
        @env.exit(2)
        return
      }
      path = Some(arg)
    } else {
      guest_args.push(arg)
    }
    continue i + 1
  }
  guard path is Some(path) else {
    @sys.stderr.write("Error: a Wasm path is required\n")
    @env.exit(2)
    return
  }
  if policy_source_dir is Some(_) && policy_path is None {
    @sys.stderr.write("Error: --policy-source-dir requires --policy\n")
    @env.exit(2)
    return
  }
  let code = try {
    let selected_policy = policy_path.map(path => {
      @runtime.Policy::load_file(path, source_dir?=policy_source_dir)
    })
    let policy = match (inherited_policy, selected_policy) {
      (Some(parent), Some(child)) => Some(parent.intersect(child))
      (Some(policy), None) | (None, Some(policy)) => Some(policy)
      (None, None) => None
    }
    let program = @runtime.Module::load_file(path)
    match
      run_cli(
        program, guest_args, test_args, policy, stack_size, no_stack_trace,
      ) {
      Completed => 0
      Exited(code) => code
      Signaled(signal) => {
        terminate_by_signal(signal)
        128 + signal
      }
      Trapped(message) => {
        @sys.stderr.write("Error: \{message}\n")
        1
      }
    }
  } catch {
    error => {
      @sys.stderr.write("Error: \{error}\n")
      1
    }
  }
  @env.exit(code)
}
