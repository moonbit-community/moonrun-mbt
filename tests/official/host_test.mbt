///|
async test "stdin byte length for multibyte input and EOF" {
  let path = build("read_bytes.in", target="wasm-gc")
  let cwd = fixture("read_bytes.in")
  @fs.write_text(cwd + "/input", "中文😄👍hello1242")
  assert_eq(run(cwd, [path], stdin=FromFile(cwd + "/input")), ("23\n", ""))
  assert_eq(run(cwd, [path]), ("0\n", ""))
}

///|
async test "async stdio under default and deny-all policies" {
  let cwd = fixture("async_stdio.in")
  let path = build("async_stdio.in")
  @fs.write_text(cwd + "/deny.json", "{}")
  @fs.write_text(cwd + "/stdin", "stdio input\n")
  for args in [[path], ["--policy", "deny.json", path]] {
    assert_eq(
      run(cwd, args, env=leak_checks(), stdin=FromFile(cwd + "/stdin")),
      ("stdout-ok\n", "stderr-ok\n"),
    )
  }
}

///|
fn leak_checks() -> Map[String, String] {
  { "MOONBIT_ASYNC_CHECK_FD_LEAK": "1", "RUST_BACKTRACE": "0" }
}

///|
async test "async host worker and completion source" {
  assert_eq(run(".", [build("async_host.in")], env=leak_checks()), ("ok\n", ""))
}

///|
async test "async host exit" {
  assert_eq(run(".", [build("async_exit.in")], code=Some(9)), ("", ""))
}

///|
fn interrupt_code() -> Int32 {
  if @sys.platform is Windows {
    0xc000013aU.reinterpret_as_int()
  } else {
    -2
  }
}

///|
async test "async host SIGINT terminates only the guest process" {
  assert_eq(
    run(
      ".",
      [build("async_signal_termination.in")],
      code=Some(interrupt_code()),
    ),
    ("", ""),
  )
}

///|
async test "async main cleans up before SIGINT termination" {
  let cwd = fixture("async_signal_main.in")
  ignore(moon(cwd, ["build", "main", "--target", "wasm"]))
  let path = cwd +
    "/_build/wasm/debug/build/moon/async_signal_main/main/main.wasm"
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      let child = @process.spawn(
        group,
        @env.get_env_var("MOONRUN_UNDER_TEST").unwrap(),
        [path],
        extra_env=leak_checks(),
        stdout=Collect,
        stderr=Collect,
        accepted_exit_code=_ => true,
        cancel_handler=@process.graceful_cancel(
          timeout=5000,
          signal=if @sys.platform is Windows { SIGBREAK } else { SIGINT },
        ),
      )
      assert_eq(child.stdout.read_exactly(6), b"ready\n")
      child.cancel()
      assert_eq(child.stdout.read_all(), b"cleanup\n")
      assert_eq(child.stderr.read_all(), b"")
      assert_eq(child.wait(), interrupt_code())
    })
  })
}

///|
async test "async resource diagnostics are opt-in" {
  let path = build("async_host_leak_check.in")
  assert_eq(run(".", [path]), ("leaked\n", ""))
  let (out, err) = run(".", [path], code=None, env=leak_checks())
  assert_eq(out, "leaked\n")
  assert_true(
    err.contains("moonrun Runtime leaked host state: async(polls=1"),
    msg=err,
  )
}

///|
async test "invalid async C buffer identifies the failed import" {
  let (out, err) = run(
    ".",
    [build("async_host_invalid_c_buffer.in")],
    code=None,
  )
  assert_eq(out, "")
  assert_true(
    err.contains("moonbitlang/async.c_buffer/c_buffer_get failed: Badf"),
    msg=err,
  )
}

///|
async test "SQLite public async completion pipes" {
  let cwd = @env.get_env_var("MOONRUN_ASYNC").unwrap()
  assert_eq(
    moon(cwd, ["test", "--target", "wasm", "src/test"], env=leak_checks()),
    "Total tests: 7, passed: 7, failed: 0.\n",
  )
}

///|
async test "SQLite statement binding order" {
  assert_eq(
    moon(
      fixture("sqlite_ffi.in"),
      ["test", "main", "--target", "wasm"],
      env=leak_checks(),
    ),
    "Total tests: 3, passed: 3, failed: 0.\n",
  )
}

///|
async test "SQLite filesystem grants and busy database" {
  let cwd = fixture("sqlite_ffi.in")
  let path = build("sqlite_ffi.in")
  for dir in ["allowed", "denied"] {
    @fs.mkdir(cwd + "/" + dir, allow_existing=true)
  }
  let (out, err) = run(
    cwd,
    ["--policy", "policy.toml", path],
    env=leak_checks(),
  )
  assert_eq(out, "ok\n")
  assert_true(@fs.exists(cwd + "/allowed/database.sqlite"))
  assert_false(@fs.exists(cwd + "/denied/database.sqlite"))
  assert_eq(
    err, "Sandbox policy blocked file read: \"denied/database.sqlite\"\n",
  )
}

///|
async test "SQLite leaked database" {
  let (out, err) = run(
    fixture("sqlite_ffi.in"),
    [build("sqlite_ffi.in", pkg="leak")],
    code=None,
    env=leak_checks(),
  )
  assert_eq(out, "leaked\n")
  assert_true(
    err.contains("moonrun Runtime leaked host state: sqlite(databases=1)"),
    msg=err,
  )
}

///|
async test "SQLite invalid handle and entered mutex" {
  for
    (pkg, cause) in [
      ("invalid_handle", "InvalidHandle"),
      ("entered_mutex", "Fault"),
    ] {
    let (out, err) = run(
      fixture("sqlite_ffi.in"),
      [build("sqlite_ffi.in", pkg~)],
      code=None,
    )
    assert_eq(out, "")
    assert_true(
      err.contains("moonbitlang/sqlite.sqlite3_close failed: " + cause),
      msg=err,
    )
  }
}

///|
async test "memory sanitizer normal lifetime" {
  assert_eq(run(".", [build("memory_sanitizer.in")]), ("ok\n", ""))
}

///|
async fn sanitizer(pkg : String, reason : String, frame : String) -> Unit {
  let (out, err) = run(".", [build("memory_sanitizer.in", pkg~)], code=None)
  assert_eq(out, "")
  assert_true(err.contains(reason), msg=err)
  assert_true(
    err.contains("/\{pkg}.\{frame}") && err.contains("__moonbit_main"),
    msg=err,
  )
}

///|
async test "memory sanitizer duplicate allocation and allocation stack" {
  sanitizer(
    "duplicate_alloc", "object 2048 is already live with size 16\nprevious allocation stack:",
    "allocate_once",
  )
}

///|
async test "memory sanitizer double free and free stack" {
  sanitizer(
    "double_free", "register-object-free failed: invalid object 4096", "free_twice",
  )
}

///|
async test "memory sanitizer leaked object and allocation stack" {
  sanitizer(
    "leak", "leaked object 8192 (16 bytes)\nallocation stack:", "leak_object",
  )
}
