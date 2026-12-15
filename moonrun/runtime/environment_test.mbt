// Compatibility regressions; original probes from moon/crates/moonrun/tests at 12e9d22e.

///|
test "console accepts non-null externref arguments" {
  let source =
    #|(module
    #| (import "console" "log" (func $log (param (ref extern))))
    #| (import "_" "hello" (global $hello externref))
    #| (func (export "_start") global.get $hello ref.as_non_null call $log))
  let output = StringBuilder()
  assert_eq(
    compile(source).run(stdout=bytes => {
      output.write_string(@utf8.decode_lossy(bytes))
    }),
    Completed,
  )
  assert_eq(output.to_string(), "hello\n")
}

///|
test "host signature adaptation still rejects incompatible types" {
  for
    source in [
      "(module (import \"console\" \"log\" (func (param i64))))", "(module (import \"ffi-bytes\" \"set\" (func (param externref i32 i32) (result i64))))",
    ] {
    let rejected = try {
      compile(source).run() |> ignore
      false
    } catch {
      @vm.LinkErrorDetail(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
}

///|
test "in-memory module names do not supply an executable origin" {
  let source =
    #|(module
    #| (import "moonbitlang/async" "c_buffer/is_null" (func $null (param i64) (result i32)))
    #| (import "moonbitlang/core" "env/current_exe" (func $exe (result i64)))
    #| (import "moonbitlang/core" "env/current_exe_dir" (func $dir (result i64)))
    #| (import "moonbitlang/async" "os_error/get_errno" (func $errno (result i32)))
    #| (func (export "_start")
    #|   call $exe call $null i32.eqz if unreachable end
    #|   call $errno i32.const INVALID i32.ne if unreachable end
    #|   call $dir call $null i32.eqz if unreachable end
    #|   call $errno i32.const INVALID i32.ne if unreachable end))
  let bytes = @encoder.encode(
    @wat.parse(
      source
      .split("INVALID")
      .join(if @sys.platform is Windows { "87" } else { "22" }),
    ),
  ).map(byte => byte.to_byte())
  assert_eq(
    @runtime.Module::from_bytes(
      Bytes::from_array(bytes),
      name="existing-looking-file.wasm",
    ).run(),
    Completed,
  )
}

///|
test "file-backed executable origin survives removal and a different run cwd" {
  let directory = @sys.tmpdir(prefix="moonrun-origin-")
  defer @sys.rmdir(directory, recursive=true) |> ignore
  @sys.mkdir(directory + "/other")
  let path = directory + @path.sep.to_string() + "café.wasm"
  let source = StringBuilder()
  source.write_string(
    (
      #|(module
      #| (import "moonbitlang/core" "env/current_exe" (func $exe (result i64)))
      #| (import "moonbitlang/core" "env/current_exe_dir" (func $dir (result i64)))
      #| (import "moonbitlang/async" "c_buffer/length" (func $len (param i64) (result i32)))
      #| (import "moonbitlang/async" "c_buffer/c_buffer_get" (func $get (param i64 i32) (result i32)))
      #| (import "moonbitlang/async" "c_buffer/free" (func $free (param i64)))
      #| (func (export "_start") (local $buffer i64)
    ),
  )
  for (name, expected) in [("exe", path), ("dir", directory)] {
    let bytes = if @sys.platform is Windows {
      @utf16.encode(expected + "\u0000", endianness=Little, bom=false)
    } else {
      @utf8.encode(expected + "\u0000")
    }
    source.write_string(
      "call $\{name} local.tee $buffer call $len i32.const \{bytes.length()} i32.ne if unreachable end\n",
    )
    for index, byte in bytes {
      source.write_string(
        "local.get $buffer i32.const \{index} call $get i32.const \{byte.to_int()} i32.ne if unreachable end\n",
      )
    }
    source.write_string("local.get $buffer call $free\n")
  }
  source.write_string("))")
  let bytes = @encoder.encode(@wat.parse(source.to_string())).map(byte => {
    byte.to_byte()
  })
  @sys.write_file(path, Bytes::from_array(bytes))
  let program = @runtime.Module::load_file(path)
  @sys.remove(path)
  assert_eq(program.run(cwd=directory + "/other"), Completed)
}

///|
test "core environment handles snapshot native bytes and report faults" {
  let source =
    #|(module
    #| (import "moonbitlang/core" "env/current_dir" (func $cwd (result i64)))
    #| (import "moonbitlang/core" "env/get_env_var" (func $get (param i32 i32) (result i64)))
    #| (import "moonbitlang/core" "env/set_env_var" (func $set (param i32 i32 i32 i32) (result i32)))
    #| (import "moonbitlang/core" "env/unset_env_var" (func $unset (param i32 i32) (result i32)))
    #| (import "moonbitlang/async" "c_buffer/is_null" (func $null (param i64) (result i32)))
    #| (import "moonbitlang/async" "c_buffer/c_buffer_get" (func $byte (param i64 i32) (result i32)))
    #| (import "moonbitlang/async" "c_buffer/free" (func $free (param i64)))
    #| (import "moonbitlang/async" "os_error/get_errno" (func $errno (result i32)))
    #| (memory 1)
    #| (data (i32.const 0) "KEYBYTES")
    #| (data (i32.const 16) "\ff\db")
    #| (func (export "_start") (local $snapshot i64) (local $empty i64)
    #|    call $cwd call $free
    #|    i32.const 0 i32.const KEYLEN i32.const 16 i32.const 2 call $set if unreachable end
    #|    i32.const 0 i32.const KEYLEN call $get local.set $snapshot
    #|    i32.const 0 i32.const KEYLEN i32.const 0 i32.const 0 call $set if unreachable end
    #|    i32.const 0 i32.const KEYLEN call $get local.tee $empty call $null if unreachable end
    #|    local.get $empty call $free
    #|    i32.const 0 i32.const KEYLEN call $unset if unreachable end
    #|    i32.const 0 i32.const KEYLEN call $get call $null i32.eqz if unreachable end
    #|    call $errno i32.const MISSING i32.ne if unreachable end
    #|    i32.const -1 i32.const 1 call $get call $null i32.eqz if unreachable end
    #|    call $errno i32.const FAULT i32.ne if unreachable end
    #|    local.get $snapshot i32.const 0 call $byte i32.const 255 i32.ne if unreachable end
    #|    local.get $snapshot call $free))
  let windows = @sys.platform is Windows
  let source = source
    .replace(old="KEYBYTES", new=if windows { "K\\00" } else { "K" })
    .replace_all(old="KEYLEN", new=if windows { "2" } else { "1" })
    .replace(old="MISSING", new=if windows { "203" } else { "2" })
    .replace(old="FAULT", new=@sys.fault_errno.to_string())
  assert_eq(compile(source).run(env={}), Completed)
}

///|
test "Windows timezone imports link portably and validate handle lifetimes" {
  let imports =
    #| (import "moonbitlang/core" "time/windows/get_dynamic_time_zone_information" (func $capture (param i32) (result i32)))
    #| (import "moonbitlang/core" "time/windows/get_time_zone_metadata" (func $meta (param i64 i32 i32) (result i32)))
    #| (import "moonbitlang/core" "time/windows/get_current_time_zone_rule" (func $rule (param i64 i32) (result i32)))
    #| (import "moonbitlang/core" "time/windows/get_dynamic_time_zone_information_effective_years" (func $years (param i64 i32) (result i32)))
    #| (import "moonbitlang/core" "time/windows/get_time_zone_information_for_year" (func $year (param i64 i32 i32) (result i32)))
    #| (import "moonbitlang/core" "time/windows/free_time_zone" (func $free (param i64) (result i32)))
  let body = if @sys.platform is Windows {
    (
      #| i32.const 65535 call $capture i32.const 487 i32.ne if unreachable end
      #| i32.const 0 call $capture if unreachable end
      #| i32.const 0 i64.load local.set $zone
      #| local.get $zone i32.const 16 i32.const 2 call $meta i32.const 122 i32.ne if unreachable end
      #| local.get $zone i32.const 16 i32.const 264 call $meta if unreachable end
      #| local.get $zone i32.const 16 call $rule if unreachable end
      #| local.get $zone i32.const 65536 i32.const 16 call $year i32.const 87 i32.ne if unreachable end
      #| local.get $zone call $free if unreachable end
      #| local.get $zone call $free i32.const 6 i32.ne if unreachable end
    )
  } else {
    (
      $| i32.const 0 call $capture i32.const \{@sys.errno_ENOTSUP} i32.ne if unreachable end
      $| i64.const 0 call $free i32.const \{@sys.errno_ENOTSUP} i32.ne if unreachable end
    )
  }
  assert_eq(
    compile(
      "(module \{imports} (memory 1) (func (export \"_start\") (local $zone i64) \{body}))",
    ).run(),
    Completed,
  )
}
