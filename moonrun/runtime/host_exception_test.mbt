// Compatibility probes from Rust moonrun's invalid_handles_and_byte_ranges test.

///|
test "ABI handle and range errors are catchable guest exceptions" {
  let imports =
    #| (import "ffi-bytes" "new" (func $new (param i32) (result externref)))
    #| (import "ffi-bytes" "get" (func $get (param externref i32) (result i32)))
    #| (import "ffi-bytes" "copy" (func $copy (param externref i32 externref i32 i32)))
    #| (import "__moonbit_fs_unstable" "begin_create_string" (func $builder (result externref)))
    #| (import "__moonbit_fs_unstable" "string_read_char" (func $read (param externref) (result i32)))
    #| (import "__moonbit_fs_unstable" "finish_create_byte_array" (func $finish (param externref) (result externref)))
  for
    operation in [
      "i32.const -1 call $new drop", "ref.null extern i32.const 0 call $get drop",
      "call $builder call $read drop", "call $builder call $finish drop", "local.get $a i32.const -1 local.get $a i32.const 0 i32.const 0 call $copy",
      "local.get $a i32.const 2 local.get $a i32.const 0 i32.const 1 call $copy",
    ] {
    let source =
      $|(module \{imports}
      $| (func (export "_start") (local $a externref)
      $|   i32.const 2 call $new local.set $a
      $|   (block $caught
      $|     (try_table (catch_all $caught) \{operation})
      $|     unreachable)))
    assert_eq(compile(source).run(), Completed, msg=operation)
  }
}

///|
test "uncaught host errors keep their diagnostic without becoming stale" {
  let imports = "(import \"ffi-bytes\" \"new\" (func $new (param i32) (result externref)))"
  let uncaught = compile(
    "(module \{imports} (func (export \"_start\") i32.const -1 call $new drop))",
  )
  assert_eq(uncaught.run(), Trapped("out of bounds array access"))
  let replaced = compile(
    (
      $|(module \{imports} (tag $other)
      $| (func (export "_start")
      $|   (block $caught
      $|     (try_table (catch_all $caught) i32.const -1 call $new drop)
      $|     unreachable)
      $|   throw $other))
    ),
  )
  assert_eq(replaced.run(), Trapped("uncaught exception"))
}

///|
test "guest traps remain uncatchable after enabling host exceptions" {
  let program = compile(
    (
      #|(module (func (export "_start")
      #| (block $caught (try_table (catch_all $caught) unreachable))))
    ),
  )
  assert_eq(program.run(no_stack_trace=true), Trapped("unreachable"))
}

///|
test "rethrow keeps the stack of the original guest exception" {
  let program = compile(
    (
      #|(module
      #| (import "exception" "tag" (tag $error))
      #| (import "exception" "throw" (func $throw))
      #| (func $initial call $throw)
      #| (func $cleanup call $throw)
      #| (func $nested call $initial)
      #| (func (export "_start")
      #|   (block $outer (result exnref)
      #|     (try_table (catch_ref $error $outer) call $nested)
      #|     return)
      #|   (block $inner (try_table (catch $error $inner) call $cleanup))
      #|   throw_ref))
    ),
  )
  guard program.run() is Trapped(message) else { fail("expected a panic") }
  assert_true(message.contains("(func 1,"), msg=message)
  assert_false(message.contains("(func 2,"), msg=message)
  assert_true(message.contains("(func 3,"), msg=message)
  assert_true(message.contains("(func 4,"), msg=message)
  assert_eq(program.run(no_stack_trace=true), Trapped("Error"))
}

///|
test "memory sanitizer keeps allocation frames when trap frames are disabled" {
  let program = compile(
    (
      #|(module
      #| (import "moonbit:ffi/memory-sanitizer" "register-object-alloc" (func $alloc (param i32 i32)))
      #| (func $allocate i32.const 16 i32.const 128 call $alloc)
      #| (func $nested call $allocate)
      #| (func (export "_start") call $nested))
    ),
  )
  guard program.run(no_stack_trace=true) is Trapped(message) else {
    fail("expected a leak report")
  }
  assert_true(message.contains("allocation stack:"), msg=message)
  assert_eq(message.split("    at ").count(), 4, msg=message)
}

///|
test "ffi-bytes.fill returns a non-null reference" {
  let program = compile(
    (
      #|(module
      #| (import "ffi-bytes" "new" (func $new (param i32) (result (ref extern))))
      #| (import "ffi-bytes" "fill" (func $fill (param (ref extern) i32 i32 i32) (result (ref extern))))
      #| (import "ffi-bytes" "get" (func $get (param (ref extern) i32) (result i32)))
      #| (func (export "_start")
      #|   i32.const 8 call $new i32.const 0 i32.const 42 i32.const 8 call $fill
      #|   i32.const 7 call $get i32.const 42 i32.ne if unreachable end))
    ),
  )
  assert_eq(program.run(), Completed)
}
