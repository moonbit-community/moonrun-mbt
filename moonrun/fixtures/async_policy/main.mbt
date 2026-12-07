///|
async fn main {
  let args = @env.args()
  if args[1] == "child" {
    try {
      @fs.write_text(args[2], "must not be written")
      raise Failure("inherited policy was bypassed")
    } catch {
      @os_error.OsError(AccessDenied, ..) => ()
      error => raise error
    }
    println("inherited policy enforced")
  } else {
    let result = @process.run(
      args[1],
      [args[2], "--policy", args[3], "--", "child", args[4]],
      stdout=Collect,
      stderr=Collect,
      extra_env={ "MOONRUN_INHERITED_POLICY": "invalid guest supplied value" },
    )
    guard result.exit_code == 0 else {
      raise Failure(
        "policy child exited \{result.exit_code}: \{result.stderr_text()}",
      )
    }
    assert_eq(result.stdout_text(), "inherited policy enforced\n")
    assert_true(
      result.stderr_text().contains("Sandbox policy blocked file write"),
    )
    println("policy transfer passed")
  }
}
