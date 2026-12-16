///|
// Run the same WAT through both CLIs for tests independent of the embedder.
async fn numeric_guest(
  text : String,
  error? : String,
  env~ : Map[String, String] = {},
) -> Unit {
  let dir = @fs.tmpdir(prefix="moonrun-import")
  defer @fs.remove(dir, recursive=true)
  @fs.write_binary(dir + "/guest.wasm", wasm(text))
  match error {
    None => assert_eq(run(dir, ["guest.wasm"], env~), ("", ""))
    Some(reason) => {
      let (out, err) = run(dir, ["guest.wasm"], code=None, env~)
      assert_eq(out, "")
      assert_true(err.contains(reason), msg=err)
    }
  }
}

///|
async test "socket ports and IPv6 scope" {
  numeric_guest(
    source(
      "numeric_host_imports", "socket_addresses_preserve_guest_port_and_scope_encoding",
    ),
  )
}

///|
async test "short socket address reports Fault" {
  numeric_guest(
    source(
      "numeric_host_imports", "short_socket_addresses_preserve_guest_fault_diagnostics",
    ),
    error="Fault",
  )
}

///|
async test "interface lookup rejects unpaired UTF-16 surrogates" {
  guard !(@sys.platform is Windows) else { return }
  let text = source(
    "numeric_host_imports", "interface_names_reject_unpaired_guest_surrogates",
  )
  // EINVAL on Darwin and Linux.
  numeric_guest(text.replace(old="{}", new="22"))
}

///|
async test "spawn job distinguishes absent stdio from zero handles" {
  let text = source(
    "numeric_host_imports", "async_resource_spawn_requires_reserved_absence_sentinel",
  )
  let rust = upstream("numeric_host_imports")
  let windows = @sys.platform is Windows
  let marker = if windows { "#[cfg(windows)]" } else { "#[cfg(unix)]" }
  let imports = literal(
    rust
    .after("fn async_resource_spawn_requires_reserved_absence_sentinel()")
    .unwrap()
    .to_owned(),
    marker,
  )
  let template = text
    .replace(old="{imports}", new=imports)
    .replace(
      old="{inputs}",
      new=if windows {
        "i32.const 0 call $env"
      } else {
        "i32.const 0 call $argv i32.const 0 call $env"
      },
    )
    .replace(old="{flags}", new=if windows { "i32.const 0" } else { "" })
  for index in -1..<3 {
    let stdio = ["call $invalid", "call $invalid", "call $invalid"]
    if index >= 0 {
      stdio[index] = "i64.const 0"
    }
    numeric_guest(
      template.replace(old="{stdio}", new=stdio.join(" ")),
      error?=if index < 0 { None } else { Some("Badf") },
    )
  }
}

///|
async test "process result distinguishes invalid handle from missing child" {
  guard !(@sys.platform is Windows) else { return }
  // The host is not its own child. ECHILD is 10 on Darwin and Linux.
  let text = source(
      "numeric_host_imports", "async_resource_process_result_rejects_zero_handle",
    )
    .replace_all(old="{pid}", new=@sys.native_pid().to_string())
    .replace(old="{badf}", new=@sys.bad_fd_errno.to_string())
    .replace(old="{child}", new="10")
  assert_eq(compile(text).run(), Completed)
}

///|
async test "current_exe without a file origin sets errno and returns null" {
  let template = source(
    "numeric_host_imports", "current_exe_imports_report_missing_origin_to_guest",
  )
  for name in ["env/current_exe", "env/current_exe_dir"] {
    assert_eq(
      compile(template.replace(old="{import}", new=name)).run(),
      Completed,
    )
  }
}

///|
async test "nullable imports agree on the null handle" {
  numeric_guest(
    source("numeric_host_imports", "nullable_imports_use_runtime_null_handle"),
  )
}

///|
async test "TLS free rejects zero handles" {
  numeric_guest(
    source("numeric_host_imports", "tls_free_rejects_zero_handle"),
    error="Badf",
  )
}

///|
async test "async and SQLite jobs reuse the worker" {
  numeric_guest(
    source(
      "numeric_host_imports", "engines_reuse_worker_for_async_and_sqlite_jobs",
    ),
    env=leak_checks(),
  )
}

///|
async test "async imports without memory during instantiation and execution" {
  numeric_guest(
    source(
      "numeric_host_imports", "async_imports_without_memory_work_during_instantiation_and_execution",
    ),
  )
}

///|
async test "async exit and signal interrupt without guest memory" {
  let template = source(
    "numeric_host_imports", "async_termination_interrupts_without_guest_memory",
  )
  let cases : Array[(String, @runtime.RunOutcome)] = [
    ("runtime/exit", Exited(7)),
    ("runtime/terminate_process_by_signal", Signaled(7)),
  ]
  for (name, expected) in cases {
    for start in ["(start $run)", "(export \"_start\" (func $run))"] {
      let text = template
        .replace(old="{import}", new=name)
        .replace(old="{start}", new=start)
      assert_eq(compile(text).run(), expected)
    }
  }
}

///|
async test "async buffers reacquire memory after growth" {
  numeric_guest(
    source("numeric_host_imports", "async_memory_is_reacquired_after_growth"),
  )
}

///|
async test "async buffers reject missing memory and invalid ranges" {
  let template = source(
    "numeric_host_imports", "async_memory_access_rejects_missing_memory_and_invalid_ranges",
  )
  for memory in ["", "(memory (export \"memory\") 1)"] {
    numeric_guest(template.replace(old="{memory}", new=memory), error="Fault")
  }
}
