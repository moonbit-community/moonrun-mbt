///|
async test "CLI guest argv, Unicode readers and exit status" {
  let path = build("cli_args.in", target="wasm-gc")
  assert_eq(run(".", [path]), ("[\"\{path}\"]\n", ""))
  assert_eq(
    run(".", [path, "--", "中文", "😄👍", "hello", "1242"]),
    (
      "[\n  \"\{path}\",\n  \"中文\",\n  \"😄👍\",\n  \"hello\",\n  \"1242\",\n]\n",
      "",
    ),
  )
  assert_eq(
    run(".", [path, "--no-stack-trace", "--", "--arg1", "--arg2", "arg3"]),
    ("[\n  \"\{path}\",\n  \"--arg1\",\n  \"--arg2\",\n  \"arg3\",\n]\n", ""),
  )
  assert_eq(run(".", [path, "--", "exit-7"], code=Some(7)), ("", ""))
}

///|
// cli_execution_options.rs
async test "response file preserves last selection and literal guest arguments" {
  let cwd = fixture("driver.in")
  let text = source(
    "cli_execution_options", "response_file_runs_the_last_selected_test_and_preserves_guest_arguments",
  )
  @fs.write_binary(cwd + "/程序 file.wasm", wasm(text))
  let padding = "padding.mbt:0-0/".repeat(3000)
  @fs.write_text(
    cwd + "/test args.rsp",
    "\u{feff}--test-args=\{padding}last.mbt:37-38 \"程序 file.wasm\" -- @guest \"\"",
  )
  assert_eq(run(cwd, ["@test args.rsp"], code=Some(37)), ("", ""))
}

///|
async test "compiler-generated JS strings, time, ffi-bytes and exit" {
  let cwd = fixture("engine_backend.in")
  ignore(moon(cwd, ["build", "--target", "wasm-gc"]))
  for
    (pkg, expected, code) in [
      ("js_string", "hello from imported constants\n11\nfalse\n", 0),
      ("time", "true\ntrue\n", 0),
      ("ffi_bytes", "A\n", 0),
      ("exit", "", 7),
    ] {
    let path = "_build/wasm-gc/debug/build/\{pkg}/\{pkg}.wasm"
    assert_eq(run(cwd, [path], code=Some(code)), (expected, ""))
  }
  assert_eq(
    moon(cwd, ["test", "js_string", "--target", "wasm-gc"]),
    "Total tests: 1, passed: 1, failed: 0.\n",
  )
}

///|
async test "bulk environment snapshots and legacy interoperability" {
  let cwd = fixture("core_environment.in")
  let path = build("core_environment.in")
  assert_eq(
    run(cwd, [path], env={ "MOONRUN_EXPECTED_CWD": cwd }),
    ("bulk environment ok\n", ""),
  )
}

///|
async test "current_exe resolves relative paths including supplementary characters" {
  let cwd = fixture("current_exe.in")
  ignore(moon(cwd, ["test", "main", "--target", "wasm", "--build-only"]))
  let bytes = @fs.read_binary(
    cwd + "/_build/wasm/debug/test/main/main.blackbox_test.wasm",
  )
  for relative in ["executable/main.wasm", "路径-𐀀/程序.wasm"] {
    let path = cwd + "/" + relative
    let dir = path.rev_before("/").unwrap().to_owned()
    @fs.mkdir(dir, allow_existing=true)
    @fs.write_binary(path, bytes)
    let (out, err) = run(cwd, ["--test-args", "main_test.mbt:0-1", relative], env={
      "MOONRUN_TEST_CURRENT_EXE": path,
      "MOONRUN_TEST_CURRENT_EXE_DIR": dir,
      "MOONBIT_ASYNC_CHECK_FD_LEAK": "1",
    })
    assert_eq(err, "")
    assert_true(out.contains("\"outcome\":\"return\""), msg=out)
  }
}

///|
async test "separate CLI processes observe their own working directories" {
  let cwd = fixture("working_directory_instances.in")
  ignore(moon(cwd, ["test", "main", "--target", "wasm", "--build-only"]))
  let path = cwd + "/_build/wasm/debug/test/main/main.blackbox_test.wasm"
  for marker in ["first", "second"] {
    let dir = cwd + "/" + marker
    @fs.mkdir(dir, allow_existing=true)
    @fs.write_text(dir + "/input.txt", marker)
    let (out, err) = run(dir, ["--test-args", "main_test.mbt:0-1", path])
    assert_eq(err, "")
    assert_true(out.contains("\"outcome\":\"return\""), msg=out)
    assert_eq(@fs.read_text(dir + "/output.txt"), marker)
    assert_eq(@fs.realpath(@fs.read_text(dir + "/cwd.txt")), dir)
  }
}

///|
async test "guest PATH mutation reaches process lookup" {
  let cwd = fixture("ambient_process_path.in")
  let bin = cwd + "/bin"
  @fs.mkdir(bin, allow_existing=true)
  let cmd = if @sys.platform is Windows {
    "moonrun-path-command.exe"
  } else {
    "moonrun-path-command"
  }
  let runner = @env.get_env_var("MOONRUN_UNDER_TEST").unwrap()
  @fs.write_binary(bin + "/" + cmd, @fs.read_binary(runner))
  @fs.chmod(bin + "/" + cmd, 0o755)
  assert_eq(
    moon(cwd, ["test", "main", "--target", "wasm"], env={
      "MOONRUN_TEST_PATH": bin,
    }),
    "Total tests: 1, passed: 1, failed: 0.\n",
  )
}

///|
async test "legacy is_windows reports the host platform" {
  let path = build("os_platform_detection", target="wasm-gc")
  let expected = if @sys.platform is Windows { "1\n" } else { "0\n" }
  assert_eq(run(".", [path]), (expected, ""))
}

///|
async test "version identifies moonrun and its build" {
  let (out, err) = run(".", ["--version"])
  assert_eq(err, "")
  assert_true(
    out.has_prefix("moonrun ") && out.contains(" (") && out.has_suffix(")\n"),
    msg=out,
  )
}

///|
async test "help describes policy shape and process modes" {
  let (out, _) = run(".", ["--help"])
  for
    phrase in [
      "Experimental: Sandbox wasm runtime host access", "JSON, TOML, or .mbtx policy file",
      "process.virtualize defaults to false", "--daemon", "--virtual-process", "deny-by-default mode",
      "\"from_host\": [\"*\"]", "\"read\": [\"*\"]", "\"spawn\": true", "net.connect containing \"api.deepseek.com:443\"",
      "Hostname connect rules also permit DNS lookup", "process.allow entries match the exact requested program",
      "Omitting args_prefix allows any arguments", "logical request, not the executable eventually selected",
      "ambient filesystem, network, and process access",
    ] {
    assert_true(out.contains(phrase), msg="Missing in --help: " + phrase)
  }
  assert_false(out.contains("--ipc-session"))
}

///|
async test "moon fmt preserves generated prebuild output" {
  let cwd = fixture("fmt_skip_prebuild_output")
  let path = cwd + "/main/generated.mbt"
  let before = @fs.read_text(path)
  ignore(moon(cwd, ["fmt"]))
  assert_eq(@fs.read_text(path), before)
}

///|
async test "macOS PATH search runs executable text and skips long candidates" {
  if !(@sys.platform is MacOS) {
    return
  }
  let cwd = fixture("ambient_process_path.in")
  let bin = cwd + "/scripts"
  @fs.mkdir(bin, allow_existing=true)
  let script = bin + "/moonrun-path-command"
  @fs.write_text(script, "[ \"$1\" = --version ]\n")
  @fs.chmod(script, 0o755)
  for path in [bin, bin + "/" + "a".repeat(350) + ":" + bin] {
    assert_eq(
      moon(cwd, ["test", "main", "--target", "wasm"], env={
        "MOONRUN_TEST_PATH": path,
      }),
      "Total tests: 1, passed: 1, failed: 0.\n",
    )
  }
}

///|
async test "uncaught guest exception has one error heading" {
  let dir = @fs.tmpdir(prefix="moonrun-throw")
  defer @fs.remove(dir, recursive=true)
  @fs.write_binary(
    dir + "/throw.wasm",
    wasm(
      (
        #|(module
        #| (import "exception" "tag" (tag $error))
        #| (import "exception" "throw" (func $throw))
        #| (func (export "_start") call $throw))
      ),
    ),
  )
  let (_, err) = run(dir, ["throw.wasm", "--no-stack-trace"], code=None)
  assert_eq(err.trim(), "Error")
}
