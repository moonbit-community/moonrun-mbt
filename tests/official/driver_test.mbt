///|
// engine_backends.rs and stack_traces.rs. Compare decoded records so JSON
// field ordering and engine-specific offsets do not affect the assertions.
async fn driver(target : String, profile : String, trace : Bool) -> Unit {
  let cwd = fixture("driver.in")
  ignore(
    moon(cwd, ["test", "--target", target, "--" + profile, "--build-only"]),
  )
  let path = "_build/\{target}/\{profile}/test/test_driver.blackbox_test.wasm"
  let args = ["--test-args", "driver_test.mbt:0-3", path]
  if !trace {
    args.push("--no-stack-trace")
  }
  let (out, err) = run(cwd, args)
  assert_eq(err, if target == "wasm" { "expected test failure\n" } else { "" })
  let records = []
  for s in out.trim().split("----- BEGIN MOON TEST RESULT -----\n").drop(1) {
    guard s.trim().strip_suffix("----- END MOON TEST RESULT -----")
      is Some(body) else {
      fail(out)
    }
    records.push(@json.parse(body))
  }
  assert_eq(records.length(), 6)
  for i in 0..<3 {
    let start : Json = {
      "type": "start",
      "file": "driver_test.mbt",
      "index": i,
      "typed_results": true,
    }
    assert_eq(records[i * 2], start)
    let result : Json = {
      "type": "result",
      "file": "driver_test.mbt",
      "index": i,
      "message": "",
      "outcome": "return",
    }
    if i != 1 {
      assert_eq(records[i * 2 + 1], result)
    }
  }
  guard records[3]
    is {
      "type": "result",
      "file": "driver_test.mbt",
      "index": 1,
      "message": String(message),
      "outcome": "panic",
      ..
    } else {
    fail(records[3].stringify())
  }
  if trace {
    assert_true(
      message.contains("    at ") &&
      message.contains("moonbit_test_driver_internal_execute"),
      msg=message,
    )
    if target == "wasm-gc" {
      assert_true(message.contains("driver_test.mbt:24"), msg=message)
    }
  } else {
    assert_eq(message, "Error")
  }
}

///|
async test "driver wasm abort stack and continuation" {
  driver("wasm", "debug", true)
}

///|
async test "driver wasm-gc abort stack and continuation" {
  driver("wasm-gc", "debug", true)
}

///|
async test "driver wasm debug no stack" {
  driver("wasm", "debug", false)
}

///|
async test "driver wasm release no stack" {
  driver("wasm", "release", false)
}

///|
async test "driver wasm-gc debug no stack" {
  driver("wasm-gc", "debug", false)
}

///|
async test "driver wasm-gc release no stack" {
  driver("wasm-gc", "release", false)
}
