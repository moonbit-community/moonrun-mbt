///|
test "tiered runs bind fresh imports and initialize globals before start" {
  let dir = @sys.tmpdir(prefix="moonrun-tiered-")
  defer @sys.rmdir(dir, recursive=true) |> ignore
  let path = dir + "/guest.wasm"
  let source =
    #|(module
    #| (import "spectest" "print_char" (func $print (param i32)))
    #| (global $counter (mut i32) (i32.const 65))
    #| (func $init global.get $counter call $print i32.const 66 global.set $counter)
    #| (start $init)
    #| (func (export "_start") global.get $counter call $print))
  let bytes = @encoder.encode_bytes(@wat.parse(source))
  @sys.write_file(path, bytes)
  for
    program in [
      @runtime.Module::load_file(path),
      @runtime.Module::from_bytes(bytes),
    ] {
    for _ in 0..<2 {
      let output = []
      assert_eq(program.run(stdout=bytes => output.push(bytes)), Completed)
      assert_eq(output.fold(init=b"", (all, bytes) => all + bytes), b"AB")
    }
  }
}

///|
test "a hot loop preserves its state and calls the host exactly once" {
  let program = compile(
    (
      #|(module
      #| (import "spectest" "print_char" (func $print (param i32)))
      #| (func (export "_start") (local $n i32)
      #|   (loop $again
      #|     local.get $n i32.const 1 i32.add local.tee $n
      #|     i32.const 2000000 i32.lt_u br_if $again)
      #|   local.get $n i32.const 1999935 i32.sub call $print))
    ),
  )
  let output = []
  assert_eq(program.run(stdout=bytes => output.push(bytes)), Completed)
  assert_eq(output.fold(init=b"", (all, bytes) => all + bytes), b"A")
}
