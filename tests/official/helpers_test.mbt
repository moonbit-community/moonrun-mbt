///|
fn fixture(name : String) -> String {
  @env.get_env_var("MOONRUN_CASES").unwrap() + "/test_cases/test_" + name
}

///|
async fn moon(
  cwd : String,
  args : Array[String],
  code~ : Int32 = 0,
  env~ : Map[String, String] = {},
) -> String {
  env["MOONRUN_OVERRIDE"] = @env.get_env_var("MOONRUN_UNDER_TEST").unwrap()
  if !@fs.exists(cwd + "/moon.work") {
    env["MOON_WORK"] = "off"
  }
  let result = @async.with_timeout(120000, () => {
    @process.run(
      "moon",
      args,
      cwd~,
      extra_env=env,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
  })
  guard result.exit_code == code else {
    fail(result.stdout_text() + result.stderr_text())
  }
  result.stdout_text()
}

///|
async fn build(
  name : String,
  target~ : String = "wasm",
  pkg~ : String = "main",
) -> String {
  let cwd = fixture(name)
  ignore(moon(cwd, ["build", "--target", target]))
  cwd + "/_build/" + target + "/debug/build/" + pkg + "/" + pkg + ".wasm"
}

///|
async fn run(
  cwd : String,
  args : Array[String],
  code~ : Int32? = Some(0),
  env~ : Map[String, String] = {},
  stdin~ : @process.ProcessInput = Empty,
) -> (String, String) {
  let runner = @env.get_env_var("MOONRUN_UNDER_TEST").unwrap()
  let result = @async.with_timeout(30000, () => {
    @process.run(
      runner,
      args,
      cwd~,
      extra_env=env,
      stdin~,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
  })
  let out = result.stdout_text()
  let err = result.stderr_text()
  if code is Some(expected) {
    assert_eq(
      result.exit_code,
      expected,
      msg="\{args.join(" ")}: \{out}\n\{err}",
    )
  } else {
    assert_true(result.exit_code > 0, msg=err)
  }
  (out, err)
}

///|
fn wasm(wat : String) -> Bytes raise {
  @encoder.encode_bytes(@wat.parse(wat))
}

///|
async fn upstream(file : String) -> String {
  @fs.read_text(@env.get_env_var("MOONRUN_CASES").unwrap() + "/" + file + ".rs")
}

///|
fn literal(text : String, marker : String) -> String raise {
  guard text.after(marker) is Some(rest) &&
    rest.after("r#\"") is Some(body) &&
    body.before("\"#") is Some(value) else {
    fail("Missing WAT after " + marker)
  }
  value.to_owned()
}

///|
// Reuse the embedded WAT fixtures from the pinned revision. Scope each
// lookup to its Rust test so a missing literal cannot select the next test.
async fn modules(file : String, name : String) -> Array[String] {
  let source = upstream(file)
  guard source.after("fn " + name + "() {") is Some(rest) &&
    rest.before("\n}") is Some(body) else {
    fail("Missing upstream test \{file}::\{name}")
  }
  let result = []
  for part in body.split("r#\"(module").drop(1) {
    guard part.before("\"#") is Some(wat) else { fail(name) }
    result.push("(module" + wat.to_owned())
  }
  result
}

///|
async fn source(file : String, name : String) -> String {
  guard modules(file, name) is [one] else {
    fail("Expected one WAT module in " + name)
  }
  one
}

///|
fn compile(text : String) -> @runtime.Module raise {
  @runtime.Module::from_bytes(wasm(text))
}
