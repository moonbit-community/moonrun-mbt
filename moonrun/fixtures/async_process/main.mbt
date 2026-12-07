///|
async fn main {
  let windows = @async.platform is Windows
  let shell = if windows { "cmd" } else { "/bin/sh" }
  let args = if windows {
    ["/d", "/c", "echo %MOONRUN_CHILD_VALUE%&exit /b 23"]
  } else {
    ["-c", "printf '%s' \"$MOONRUN_CHILD_VALUE\"; exit 23"]
  }
  let result = @process.run(shell, args, stdout=Collect, stderr=Collect, extra_env={
    "MOONRUN_CHILD_VALUE": "child environment",
  })
  assert_eq(result.exit_code, 23)
  assert_eq(result.stdout_text().trim().to_owned(), "child environment")
  assert_true(result.stderr_binary().is_empty())
  @async.all(
    Array::makei(10, _ => {
      () => {
        let args = if windows {
          ["/d", "/c", "exit /b 0"]
        } else {
          ["-c", "exit 0"]
        }
        assert_eq(@process.run(shell, args).exit_code, 0)
      }
    }),
  )
  |> ignore
  let directory = @fs.tmpdir(prefix="moonrun-process-")
  defer @fs.remove(directory, recursive=true)
  let args = if windows {
    ["/d", "/c", "echo child>created"]
  } else {
    ["-c", "printf child > created"]
  }
  assert_eq(@process.run(shell, args, cwd=directory).exit_code, 0)
  assert_eq(@fs.read_text(directory + "/created").trim().to_owned(), "child")
  let args = if windows {
    ["/d", "/c", "ping -n 30 127.0.0.1 >nul"]
  } else {
    ["-c", "exec sleep 30"]
  }
  @async.with_task_group(group => {
    let child = @process.spawn(group, shell, args)
    child.cancel()
    assert_true(child.pid > 0)
  })
  if windows {
    assert_eq(
      @process.run(shell, [
        "/d", "/c", "echo child stdout&echo child stderr 1>&2",
      ]).exit_code,
      0,
    )
  } else {
    assert_eq(
      @process.run(shell, [
        "-c", "printf 'child stdout\\n'; printf 'child stderr\\n' >&2",
      ]).exit_code,
      0,
    )
  }
  println("async process passed")
}
