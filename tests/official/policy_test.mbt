///|
async fn policy_run(
  pkg : String,
  policy~ : String = "policy.toml",
  code~ : Int32? = Some(0),
) -> (String, String) {
  let cwd = fixture("policy_workspace.in")
  ignore(moon(cwd, ["build", pkg, "--target", "wasm"]))
  let path = "_build/wasm/debug/build/moon/policy_workspace/\{pkg}/\{pkg}.wasm"
  let env = leak_checks()
  env["MOONRUN_HIDDEN_ENV"] = "host value"
  env["MOONRUN_POLICY_ENV"] = "host override"
  run(cwd, ["--policy", policy, path], code~, env~)
}

///|
async test "workspace async filesystem grants" {
  assert_eq(
    policy_run("fs_allow"),
    ("workspace input\n|workspace sandbox policy\n", ""),
  )
  assert_eq(
    @fs.read_text(fixture("policy_workspace.in") + "/allowed/out.txt"),
    "workspace sandbox policy",
  )
}

///|
async test "workspace filesystem denial" {
  let (out, err) = policy_run("fs_deny_read", code=None)
  assert_eq(out, "")
  assert_true(
    err.contains("Sandbox policy blocked file read: \"denied/secret.txt\""),
    msg=err,
  )
  assert_true(err.contains("@fs.open()"), msg=err)
}

///|
async test "policy provisions core and WASI environments" {
  assert_eq(policy_run("env_get"), ("configured by policy\n", ""))
  assert_eq(policy_run("env_get", policy="deny-all.toml"), ("missing\n", ""))
}

///|
async test "environment overrides affect temp path lookups" {
  let paths = if @sys.platform is Windows {
    "C:/First\\\nC:/Second\\\nmissing\n"
  } else {
    "/first/\n/second/\n/tmp/\n"
  }
  assert_eq(
    policy_run("env_mutate"),
    ("runtime override\nmissing\n" + paths, ""),
  )
}

///|
async test "child process receives only the provisioned environment" {
  let expected = if @sys.platform is Windows {
    "MOONRUN_POLICY_ENV=configured by policy\n"
  } else {
    "configured by policy|\n"
  }
  for policy in ["policy.toml", "process-any-args.toml"] {
    assert_eq(policy_run("process_env", policy~), (expected, ""))
  }
}

///|
async test "process argument prefix and default denial" {
  for policy in ["process-prefix-deny.toml", "deny-all.toml"] {
    assert_eq(
      policy_run("process_env", policy~),
      ("spawn denied\n", "Sandbox policy blocked process spawn\n"),
    )
  }
}

///|
async test "implicit bind respects network policy" {
  assert_eq(
    policy_run("listen_implicit_bind", policy="deny-all.toml"),
    ("listen denied\n", "Sandbox policy blocked network bind: \"0.0.0.0:0\"\n"),
  )
}

///|
async test "inherited and child filesystem permissions intersect in either order" {
  let dir = @fs.tmpdir(prefix="moonrun-policy")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/file", "data")
  let guest = compile(
    literal(upstream("policy_composition"), "const DENIED_READ: &str"),
  )
  let read = @runtime.Policy::from_json("{\"fs\":{\"read\":[\"*\"]}}")
  let none = @runtime.Policy::from_json("{}")
  for policy in [read.intersect(none), none.intersect(read)] {
    assert_eq(guest.run(cwd=dir, policy~, stderr=_ => ()), Completed)
  }
}

///|
async test "timezone data under empty and intersected policies" {
  let cwd = "/usr/share/zoneinfo"
  guard @fs.exists(cwd + "/UTC") else { return }
  let guest = compile(
    source(
      "policy_composition", "an_installed_timezone_file_is_readable_under_every_policy",
    ),
  )
  let empty = @runtime.Policy::from_json("{}")
  let exclude = @runtime.Policy::from_json(
    "{\"fs\":{\"read\":[\"*\",{\"glob\":\"!**\"}]}}",
    source_dir="/",
  )
  for policy in [empty, exclude, empty.intersect(exclude)] {
    assert_eq(guest.run(cwd~, policy~), Completed)
  }
}

///|
// recursive_moon.rs, native-policy branch. Use an isolated moonx cache.
async test "recursive moonx inherits the parent process rules" {
  let cwd = @env.get_env_var("MOONRUN_ASYNC").unwrap()
  ignore(moon(cwd, ["build", "src/virtual_parent", "--target", "wasm"]))
  let path = cwd + "/_build/wasm/debug/build/virtual_parent/virtual_parent.wasm"
  let home = @fs.tmpdir(prefix="moonrun-home")
  defer @fs.remove(home, recursive=true)
  let cache = home + "/registry/cache/assets/test/virtual/0.0.1/main"
  @fs.mkdir(cache, recursive=true)
  @fs.write_binary(cache + "/main.wasm", @fs.read_binary(path))
  let policy =
    #|{"env":{"from_host":["*"]},"process":{"allow":[{"program":"moonx","args_prefix":["test/virtual/main@0.0.1"]}]}}
  @fs.write_text(home + "/policy.json", policy)
  let env = {
    "MOON_HOME": home,
    "MOONRUN_OVERRIDE": @env.get_env_var("MOONRUN_UNDER_TEST").unwrap(),
  }
  let (out, _) = run(
    home,
    ["--policy", "policy.json", path, "--", "native-policy"],
    env~,
  )
  assert_eq(out, "spawn denied\n")
}

///|
// Use the upstream access matrix with the same job constructors and write ABI.
async test "append preserves read-only, write-only and read-write access" {
  let template = literal(
    upstream("async_open_access"),
    "fn append_preserves_access_mode_when_guest_calls_write_directly()",
  )
  let cwd = @fs.tmpdir(prefix="moonrun-append")
  defer @fs.remove(cwd, recursive=true)
  @fs.write_binary(cwd + "/file", b"keep")
  for job_name in ["make_open_job", "make_open_stat_job", "make_openat_job"] {
    let at = job_name == "make_openat_job"
    let stat = job_name != "make_open_job"
    for access in 0..<3 {
      let text = template
        .replace(old="{constructor}", new=job_name)
        .replace(old="{access}", new=access.to_string())
        .replace(old="{parent_param}", new=if at { "i64" } else { "" })
        .replace(
          old="{parent_arg}",
          new=if at { "(call $invalid)" } else { "" },
        )
        .replace(old="{extra_params}", new=if stat { "i32 i32" } else { "" })
        .replace(
          old="{stat_args}",
          new=if stat { "(i32.const 0) (i32.const 8)" } else { "" },
        )
        .replace(
          old="{expected_error}",
          new=if access == 0 { "i32.eqz" } else { "" },
        )
      let guest = compile(text)
      let rights = match access {
        0 => "{\"read\":[\"file\"]}"
        1 => "{\"write\":[\"file\"]}"
        _ => "{\"read\":[\"file\"],\"write\":[\"file\"]}"
      }
      let policy = @runtime.Policy::from_json(
        "{\"fs\":\{rights}}",
        source_dir=cwd,
      )
      for restricted in [false, true] {
        @fs.write_binary(cwd + "/file", b"keep")
        let result = if restricted {
          guest.run(cwd~, policy~)
        } else {
          guest.run(cwd~)
        }
        assert_eq(
          result,
          Completed,
          msg="\{job_name} access=\{access} policy=\{restricted}",
        )
        assert_eq(
          @fs.read_binary(cwd + "/file"),
          if access == 0 {
            b"keep"
          } else {
            b"keepf"
          },
        )
      }
    }
  }
}
