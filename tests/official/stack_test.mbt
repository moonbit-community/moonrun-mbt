///|
// Compare guest names and locations, ignoring engine-specific frame suffixes.
async test "wasm-gc CLI stacks for tuples, generics, methods, closures and panic" {
  let path = build("stack_trace.in", target="wasm-gc")
  for
    (mode, expected) in [
      ("", ["abort_with_tuple", "default_abort_chain"]),
      ("abort-generic-int", ["abort_generic[Int]"]),
      ("abort-generic-tuple", ["abort_generic[(Int, String)]"]),
      ("abort-method", ["CrashBox::abort_method"]),
      (
        "abort-closure",
        ["abort_via_closure.inner[stamp=", "abort_via_closure "],
      ),
      ("panic-result", ["panic_with_result"]),
    ] {
    let args = if mode == "" { [path] } else { [path, "--", mode] }
    let (_, err) = run(".", args, code=None)
    let frames = err
      .split("\n")
      .filter(line => line.has_prefix("    at "))
      .collect()
    assert_eq(frames.length(), expected.length() + 1, msg=err)
    for i, name in expected {
      assert_true(frames[i].contains("@username/hello/main." + name), msg=err)
    }
    assert_true(frames[expected.length()].contains("__moonbit_main"), msg=err)
    for frame in frames {
      assert_true(frame.contains("main.mbt:") && frame.contains("0x"), msg=err)
    }
  }
}

///|
async test "missing, invalid and valid source maps, and --no-stack-trace" {
  let cwd = @fs.tmpdir(prefix="moonrun-map")
  defer @fs.remove(cwd, recursive=true)
  let path = build("stack_trace.in", target="wasm-gc")
  @fs.write_binary(cwd + "/main.wasm", @fs.read_binary(path))
  for
    map in [
      "", "invalid source map", "{\"sources\":[\"example.mbt\"],\"mappings\":\"AAAA\"}",
    ] {
    if map != "" {
      @fs.write_text(cwd + "/main.wasm.map", map)
    }
    let (_, err) = run(cwd, ["main.wasm"], code=None)
    assert_true(
      err.contains("unreachable") &&
      err.contains("abort_with_tuple") &&
      err.contains("0x"),
      msg=err,
    )
    assert_eq(err.contains("example.mbt:1"), map.has_prefix("{"), msg=err)
  }
  let (_, err) = run(cwd, ["main.wasm", "--no-stack-trace"], code=None)
  assert_eq(err.trim().split("\n").count(), 1)
  assert_true(err.contains("unreachable"), msg=err)
}

///|
async fn test_trace(selection : Array[String], frame : String) -> Unit {
  let out = moon(
    fixture("stack_trace.in"),
    ["test", "--target", "wasm-gc", ..selection],
    code=2,
  )
  assert_true(out.contains("Total tests: 1, passed: 0, failed: 1."), msg=out)
  assert_true(
    out.contains(frame) &&
    out.contains("main.mbt:") &&
    out.contains("moonbit_test_driver_internal_execute.wrapper"),
    msg=out,
  )
}

///|
async test "filtered closure failure retains guest and driver frames" {
  test_trace(
    ["--filter", "stacktrace test abort closure"],
    "abort_via_closure.inner",
  )
}

///|
async test "indexed method failure retains guest and driver frames" {
  test_trace(["main/main.mbt", "--index", "1"], "CrashBox::abort_method")
}
