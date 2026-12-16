///|
async test "embedded guest exit leaves the host usable" {
  let guest = @runtime.Module::load_file(build("cli_args.in", target="wasm-gc"))
  for _ in 0..<2 {
    assert_eq(guest.run(args=["exit-7"]), Exited(7))
  }
}

///|
async test "invalid module fails while loading" {
  let path = fixture("engine_backend.in") + "/invalid.wasm"
  @fs.write_binary(path, b"not WebAssembly")
  assert_true(
    (Some(@runtime.Module::load_file(path)) catch { _ => None }) is None,
  )
}

///|
async test "loaded module runs twice after removal" {
  let path = build("engine_backend.in", pkg="plain")
  let guest = @runtime.Module::load_file(path)
  @fs.remove(path)
  for _ in 0..<2 {
    assert_eq(guest.run(), Completed)
  }
}

///|
async test "engine initializes only the requested entry point" {
  let guest = compile(
    source("engine_backends", "engine_backend_reuses_compiled_modules"),
  )
  for _ in 0..<2 {
    assert_eq(guest.run(), Completed)
  }
}

///|
async test "engine JS string builtins" {
  assert_eq(
    compile(
      source("engine_backends", "engine_backends_support_js_string_builtins"),
    ).run(),
    Completed,
  )
}

///|
async test "engine repeated imports" {
  assert_eq(
    compile(
      source("engine_backends", "engine_backends_support_repeated_imports"),
    ).run(),
    Completed,
  )
}

///|
async test "engine test driver string bridge" {
  let guest = compile(
    source(
      "engine_backends", "engine_backends_support_test_driver_string_bridge",
    ),
  )
  let mut out = b""
  assert_eq(
    guest.run(test_args="main_test.mbt:0-1", stdout=b => out += b),
    Completed,
  )
  assert_eq(out, b"")
}

///|
async test "optional driver initializer runs once before zero or two tests" {
  let template = source(
    "engine_backends", "engine_backends_test_driver_initialization_is_optional_and_runs_once",
  )
  for init in ["", "_initialize", "_start"] {
    for (count, args) in [("0", ""), ("2", "main_test.mbt:0-1,1-2")] {
      let wat = template
        .replace(
          old="{export}",
          new=if init == "" { "" } else { "(export \"\{init}\")" },
        )
        .replace(old="{initialized}", new=if init == "" { "1" } else { "0" })
        .replace(
          old="{unused_start}",
          new=if init == "_initialize" {
            "(func (export \"_start\") unreachable)"
          } else {
            ""
          },
        )
        .replace(old="{test_count}", new=count)
      assert_eq(compile(wat).run(test_args=args), Completed)
    }
  }
}

///|
async test "driver initialization failure prevents execute and finish" {
  let template = source(
    "engine_backends", "engine_backends_test_driver_initialization_failure_stops_execution",
  )
  for entry in ["_initialize", "_start"] {
    for init in ["unreachable", "i32.const 7 call $exit"] {
      let wat = template
        .replace(old="{export}", new=entry)
        .replace(old="{initialize}", new=init)
        .replace(
          old="{unused_start}",
          new=if entry == "_initialize" {
            "(func (export \"_start\") i32.const 11 call $exit)"
          } else {
            ""
          },
        )
      let result = compile(wat).run(test_args="main_test.mbt:0-1")
      if init == "unreachable" {
        assert_true(result is Trapped(_))
      } else {
        assert_eq(result, Exited(7))
      }
    }
  }
}

///|
async test "uncaught failures are guest traps" {
  let cases = modules(
    "engine_outcomes", "engine_backend_classifies_uncaught_wasm_failures_as_guest_failures",
  )
  assert_eq(cases.length(), 5)
  for i, text in cases {
    let args = if i == 4 { Some("") } else { None }
    assert_true(compile(text).run(test_args?=args) is Trapped(_), msg=text)
  }
}

///|
async test "handled guest failure stays inside the test driver" {
  let guest = compile(
    source(
      "engine_outcomes", "engine_backend_keeps_handled_test_failures_inside_the_test_driver",
    ),
  )
  let mut out = b""
  assert_eq(
    guest.run(test_args="main_test.mbt:0-1", stdout=b => out += b),
    Completed,
  )
  assert_true(@utf8.decode(out).contains("\"outcome\":\"panic\""))
}

///|
async test "unresolved import identifies the module and function" {
  let guest = compile(
    source(
      "engine_outcomes", "engine_backend_preserves_instantiation_link_errors",
    ),
  )
  try guest.run() catch {
    error => {
      let message = error.to_string()
      assert_true(
        message.contains("__moonbit_sys_unstable") &&
        message.contains("missing"),
        msg=message,
      )
    }
  } noraise {
    _ => fail("unresolved import was accepted")
  }
}

///|
// The synchronous MoonBit embedding API has no spawn_blocking equivalent.
// Keep both upstream guests live together using separate runner processes.
async test "concurrent HTTP guests serve independent responses" {
  let cwd = fixture("concurrent_http_instances.in")
  ignore(moon(cwd, ["build", "main", "--target", "wasm"]))
  let path = cwd +
    "/_build/wasm/debug/build/moon/concurrent_http_instances/main/main.wasm"
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      let guests = []
      for label in ["first", "second"] {
        let ready = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
        defer ready.close()
        let proc = @process.spawn(
          group,
          @env.get_env_var("MOONRUN_UNDER_TEST").unwrap(),
          [path, "--", ready.local_addr().port.to_string(), label],
        )
        let conn = ready.accept()
        defer conn.close()
        let port = @utf8.decode(conn.read_all())
        guests.push((proc, port, label))
      }
      for (proc, port, label) in guests {
        let client = @socket.Tcp::connect(
          @socket.Addr::parse("127.0.0.1:" + port),
        )
        defer client.close()
        client.write(
          b"GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
        )
        let reply = @utf8.decode(client.read_all())
        assert_true(
          reply.has_prefix("HTTP/1.1 200") && reply.contains(label),
          msg=reply,
        )
        assert_eq(proc.wait(), 0)
      }
    })
  })
}

///|
async test "fixed root must be an existing directory" {
  let dir = @fs.tmpdir(prefix="moonrun-cwd")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/file", "")
  let guest = compile(
    source("working_directory", "fixed_root_must_be_an_existing_directory"),
  )
  for cwd in [dir + "/missing", dir + "/file"] {
    try guest.run(cwd~) catch {
      _ => ()
    } noraise {
      _ => fail(cwd)
    }
  }
}

///|
async test "relative working directory is canonicalized without changing the host" {
  let cwd = @env.current_dir()
  let text = source(
    "working_directory", "relative_fixed_root_is_canonicalized_before_guest_execution",
  )
  let expected = @json.to_json(@fs.realpath(".."))
  let guest = compile(
    text.replace(old="{expected:?}", new=expected.stringify()),
  )
  assert_eq(guest.run(cwd=".."), Completed)
  assert_eq(@env.current_dir(), cwd)
}

///|
async test "empty remove_dir preserves the execution directory" {
  let cwd = @fs.tmpdir(prefix="moonrun-dir")
  defer @fs.remove(cwd, recursive=true)
  @fs.write_text(cwd + "/keep.txt", "keep")
  let guest = compile(
    source(
      "working_directory", "empty_status_remove_dir_does_not_delete_the_execution_directory",
    ),
  )
  assert_eq(guest.run(cwd~), Completed)
  assert_eq(@fs.read_text(cwd + "/keep.txt"), "keep")
}

///|
async test "async filesystem jobs and SQLite databases use the configured cwd" {
  let cwd = @fs.tmpdir(prefix="moonrun-fixed")
  defer @fs.remove(cwd, recursive=true)
  let mkdir = compile(
    source("working_directory", "async_filesystem_jobs_use_the_fixed_directory"),
  )
  assert_eq(mkdir.run(cwd~), Completed)
  assert_true(@fs.kind(cwd + "/d") is Directory)
  let db = compile(
    source(
      "working_directory", "relative_sqlite_database_uses_the_execution_directory",
    ),
  )
  assert_eq(db.run(cwd~), Completed)
  assert_true(@fs.kind(cwd + "/db.sqlite") is Regular)
}

///|
async test "native guest process identity" {
  let text = literal(upstream("guest_process_control"), "\"identity\" => {")
  assert_eq(compile(text).run(), Exited(@sys.native_pid()))
}
