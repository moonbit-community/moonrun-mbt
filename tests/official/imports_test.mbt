///|
async test "UTF-16 string builders" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "strings_preserve_utf16_units_and_builder_snapshots",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "byte builder mutation" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "byte_builders_copy_on_finish_and_readers_observe_mutation",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "byte operations preserve overlap, clamping and UTF-16" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "byte_operations_preserve_overlap_clamping_and_utf16",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "byte memory growth and independent copies" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "byte_memory_is_reacquired_after_growth_and_copies_are_independent",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "string array end sentinel" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "array_helpers_and_string_array_end_sentinel_are_preserved",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "fractional slice indices" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "fractional_slice_indices_truncate_before_relative_clamping",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "large byte to string conversion" {
  assert_eq(
    compile(
      source(
        "v8_native_imports", "byte_to_string_conversion_does_not_depend_on_js_argument_stack_limits",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "host exception matches imported tag" {
  assert_eq(
    compile(
      source("engine_outcomes", "host_exception_matches_the_imported_wasm_tag"),
    ).run(),
    Completed,
  )
}

///|
async test "legacy byte readers retain independent positions" {
  assert_eq(
    compile(
      source(
        "legacy_host_imports", "byte_builders_snapshot_and_readers_have_independent_positions",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "legacy argument readers retain Unicode and position" {
  let text = source(
    "legacy_host_imports", "legacy_arguments_preserve_unicode_and_reader_positions",
  )
  let guest = @runtime.Module::from_bytes(wasm(text), name="legacy-args.wasm")
  for _ in 0..<2 {
    assert_eq(guest.run(args=["λ🦀"]), Completed)
  }
}

///|
async test "legacy environment can be explicitly empty" {
  assert_eq(
    compile(
      source(
        "legacy_host_imports", "explicit_empty_environment_does_not_inherit_host_entries",
      ),
    ).run(env={}),
    Completed,
  )
}

///|
async test "guest references are distinct from host strings" {
  assert_eq(
    compile(
      source("legacy_host_imports", "guest_gc_references_are_not_host_strings"),
    ).run(),
    Completed,
  )
}

///|
async test "legacy process exit stops execution" {
  let text = source(
    "legacy_host_imports", "legacy_process_exit_stops_guest_execution",
  )
  let platform = if @sys.platform is Windows { "1" } else { "0" }
  assert_eq(compile(text.replace(old="{}", new=platform)).run(), Exited(17))
}

///|
async test "legacy stdio and time without guest memory" {
  let guest = compile(
    source(
      "legacy_host_imports", "legacy_stdio_and_time_work_without_guest_memory",
    ),
  )
  let mut input = @utf8.encode("λ🦀")
  let mut out = b""
  let mut err = b""
  let result = guest.run(
    stdin=() => {
      let chunk = input
      input = b""
      chunk
    },
    stdout=chunk => out += chunk,
    stderr=chunk => err += chunk,
  )
  assert_eq(result, Completed)
  assert_eq(out, @utf8.encode("λ"))
  assert_eq(err, @utf8.encode("🦀"))
}

///|
async test "WASI argument memory is fresh across runs" {
  let guest = compile(
    source(
      "wasi_imports", "arguments_and_memory_are_fresh_across_calls_and_runs",
    ),
  )
  for _ in 0..<2 {
    assert_eq(guest.run(args=["x"]), Completed)
  }
}

///|
async test "WASI write reacquires memory and reports errno" {
  let guest = compile(
    source("wasi_imports", "write_reacquires_memory_and_reports_errno"),
  )
  let mut out = b""
  assert_eq(guest.run(stdout=chunk => out += chunk), Completed)
  assert_eq(out, b"A")
}

///|
async test "WASI close without memory" {
  assert_eq(
    compile(source("wasi_imports", "descriptor_close_does_not_require_memory")).run(),
    Completed,
  )
}

///|
async test "WASI directory cookies and rights retain high bits" {
  let dir = @fs.tmpdir(prefix="wasi-cookie")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/entry", "content")
  let guest = compile(
    source(
      "wasi_imports", "i64_rights_and_directory_cookies_preserve_high_bits",
    ),
  )
  assert_eq(guest.run(cwd=dir), Completed)
}

///|
async test "WASI readlink after growth" {
  guard !(@sys.platform is Windows) else { return }
  let dir = @fs.tmpdir(prefix="wasi-link")
  defer @fs.remove(dir, recursive=true)
  @sys.symlink(target="target", dir + "/link")
  assert_eq(
    compile(source("wasi_imports", "readlink_copies_into_grown_memory")).run(
      cwd=dir,
    ),
    Completed,
  )
}

///|
async test "WASI stdio, filesystem surface and exit" {
  guard modules("wasi_imports", "engines_share_the_full_wasi_surface")
    is [stdio, surface, exit] else {
    fail("missing WASI modules")
  }
  let cwd = @fs.tmpdir(prefix="wasi-surface")
  defer @fs.remove(cwd, recursive=true)
  @fs.write_text(cwd + "/stdin", "wasi stdio\n")
  @fs.write_binary(cwd + "/stdio.wasm", wasm(stdio))
  assert_eq(
    run(cwd, ["stdio.wasm"], stdin=FromFile(cwd + "/stdin")),
    ("wasi stdio\n", ""),
  )
  @fs.write_text(
    cwd + "/policy.json",
    (
      #|{"fs":{"read":["."],"write":["."]}}
    ),
  )
  @fs.write_binary(cwd + "/surface.wasm", wasm(surface))
  assert_eq(
    run(cwd, ["--policy", "policy.json", "surface.wasm", "--", "alpha"]),
    ("", ""),
  )
  assert_false(@fs.exists(cwd + "/dir"))
  @fs.write_binary(cwd + "/exit.wasm", wasm(exit))
  assert_eq(run(cwd, ["exit.wasm"], code=Some(7)), ("", ""))
}

///|
async test "WASI exit without memory unwinds start sections and exported calls" {
  let template = source(
    "wasi_imports", "exit_without_memory_unwinds_start_sections_and_exported_calls",
  )
  for (exported, start) in [("(export \"_start\")", ""), ("", "(start $run)")] {
    for code in [0, 9] {
      let text = template
        .replace(old="{export}", new=exported)
        .replace(old="{start}", new=start)
        .replace(old="{code}", new=code.to_string())
      assert_eq(compile(text).run(), Exited(code))
    }
  }
}

///|
async test "SQLite adapter" {
  assert_eq(
    compile(
      source(
        "test/engine_backends", "engine_backends_share_the_sqlite_wasm_adapter",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "JS byte adapter" {
  let text = source(
    "test/engine_backends", "engine_backends_share_the_js_byte_adapter",
  )
  let cwd = fixture("engine_backend.in")
  @fs.write_binary(cwd + "/bytes.wasm", wasm(text))
  assert_eq(run(cwd, ["bytes.wasm"]), ("", ""))
}

///|
async test "memory sanitizer adapter" {
  assert_eq(
    compile(
      source(
        "test/engine_backends", "engine_backends_share_the_memory_sanitizer_adapter",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "async host adapter" {
  assert_eq(
    compile(
      source(
        "test/engine_backends", "engine_backends_share_the_async_host_adapter",
      ),
    ).run(),
    Completed,
  )
}

///|
async test "Windows timezone imports on Unix return ENOTSUP without writing" {
  guard !(@sys.platform is Windows) else { return }
  let text = upstream("local_timezone")
  let imports = literal(text, "const IMPORTS: &str")
  let template = literal(text, "fn run(body: &str)")
  let body = literal(
    text, "fn windows_imports_link_on_unix_and_return_native_not_supported()",
  )
  let wat = template
    .replace(old="{IMPORTS}", new=imports)
    .replace(old="{body}", new=body)
    .replace_all(old="{code}", new=@sys.errno_ENOTSUP.to_string())
  assert_eq(
    compile(wat).run(policy=@runtime.Policy::from_json("{}")),
    Completed,
  )
}
