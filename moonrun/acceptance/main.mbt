///|
async fn main {
  if @env.args()[1] == "--child-output" {
    @stdio.stdout.write(Bytes::from_array(FixedArray::make(131072, b'x')))
    @stdio.stderr.write(Bytes::from_array(FixedArray::make(131072, b'y')))
    return
  }
  let program = @runtime.Module::load_file(@env.args()[1])
  if @env.args().get(2) == Some("process-output") {
    for _ in 0..<10 {
      let output : Array[Byte] = []
      let errors : Array[Byte] = []
      assert_eq(
        program.run(
          args=[@env.args()[0]],
          stdout=bytes => output.push_iter(bytes.iter()),
          stderr=bytes => errors.push_iter(bytes.iter()),
        ),
        Completed,
      )
      assert_eq(output.length(), 131072 + 17)
      assert_eq(
        Bytes::from_array(output[:131072]),
        Bytes::from_array(FixedArray::make(131072, b'x')),
      )
      assert_eq(Bytes::from_array(output[131072:]), b"output completed\n")
      assert_eq(
        Bytes::from_array(errors),
        Bytes::from_array(FixedArray::make(131072, b'y')),
      )
    }
    println("buffered child output survives run completion")
    return
  }
  if @env.args().get(2) == Some("process-exit") {
    let output : Array[Byte] = []
    // Start timing guest execution at the first poll, after JIT compilation.
    let mut deadline : Int64? = None
    let control = @runtime.RunControl(poll=() => {
      let now = @async.now()
      match deadline {
        None => {
          deadline = Some(now + 1500L)
          None
        }
        Some(limit) if now >= limit => Some(@signal.Signal::SIGINT.to_int())
        _ => None
      }
    })
    let result = program.run(
      control~,
      stdout=bytes => output.push_iter(bytes.iter()),
      stderr=_ => (),
    )
    assert_eq(result, Completed)
    assert_eq(
      Bytes::from_array(output),
      if @async.platform is Windows {
        b"direct child exited\n"
      } else {
        b"descendant stdout\ndirect child exited\n"
      },
    )
    println("child exit is independent of descendant output EOF")
    return
  }
  if @env.args().get(2) == Some("orphan") {
    let directory = @fs.tmpdir(prefix="moonrun-orphan-")
    defer @fs.remove(directory, recursive=true)
    let path = directory + "/result"
    assert_eq(program.run(args=[directory]), Completed)
    @async.with_timeout(5000, () => {
      while !@fs.exists(path) {
        @async.sleep(10)
      }
    })
    assert_eq(@fs.read_text(path).trim().to_owned(), "orphan")
    println("orphan outlived embedded guest")
    return
  }
  if @env.args().get(2) == Some("cancel") {
    for _ in 0..<3 {
      check_cancellation(program)
    }
    println("embedded network cancellation passed")
    return
  }
  if @env.args().get(2) == Some("process-failure") {
    let reads = Ref(0)
    let output : Array[Byte] = []
    assert_eq(
      program.run(
        stdin=() => {
          reads.val += 1
          b""
        },
        stdout=bytes => output.push_iter(bytes.iter()),
      ),
      Completed,
    )
    assert_eq(reads.val, 0)
    assert_eq(Bytes::from_array(output), b"missing process rejected\n")
    println("failed spawn preserved embedding stdin")
    return
  }
  let network = @env.args().get(2) == Some("network")
  let process = @env.args().get(2) == Some("process")
  let run = () => {
    let input_sent = Ref(false)
    let output : Array[Byte] = []
    let errors : Array[Byte] = []
    let outcome = program.run(
      stdin=() => {
        if input_sent.val {
          b""
        } else {
          input_sent.val = true
          b"hello\x00world\xff"
        }
      },
      stdout=bytes => output.push_iter(bytes.iter()),
      stderr=bytes => errors.push_iter(bytes.iter()),
    )
    assert_eq(
      outcome,
      Completed,
      msg=@utf8.decode_lossy(Bytes::from_array(errors)),
    )
    assert_eq(
      Bytes::from_array(output),
      if process {
        if @async.platform is Windows {
          b"child stdout\r\nasync process passed\n"
        } else {
          b"child stdout\nasync process passed\n"
        }
      } else if network {
        b"async TCP and UDP passed\n"
      } else {
        b"hello\x00world\xff"
      },
    )
    assert_eq(
      Bytes::from_array(errors),
      if process {
        if @async.platform is Windows {
          b"child stderr\r\n"
        } else {
          b"child stderr\n"
        }
      } else if network {
        b""
      } else {
        b"stderr\n"
      },
    )
  }
  run()
  run()
  println(
    if process {
      "embedded async process passed"
    } else if network {
      "embedded async networking passed"
    } else {
      "embedded async stdio passed"
    },
  )
}

///|
async fn check_cancellation(program : @runtime.Module) -> Unit {
  let output : Array[Byte] = []
  let deadline = Ref(0L)
  let sent = Ref(false)
  let control = @runtime.RunControl(poll=() => {
    if deadline.val > 0L && @async.now() >= deadline.val && !sent.val {
      sent.val = true
      Some(@signal.Signal::SIGINT.to_int())
    } else {
      None
    }
  })
  assert_eq(
    program.run(control~, stdout=bytes => {
      output.push_iter(bytes.iter())
      if deadline.val == 0L && output.contains(b'\n') {
        deadline.val = @async.now() + 20L
      }
    }),
    Signaled(@signal.Signal::SIGINT.to_int()),
  )
  assert_true(sent.val)
  let address = @socket.Addr::parse(
    @utf8.decode(Bytes::from_array(output)).trim().to_owned(),
  )
  try {
    let connection = @socket.Tcp::connect(address)
    connection.close()
    raise Failure("cancelled guest left its listener open")
  } catch {
    @os_error.OsError(ConnectionRefused, ..) => ()
    error => raise error
  }
}
