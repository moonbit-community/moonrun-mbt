///|
async test "cached code binds fresh imports and invalidates by binary content" {
  let dir = @sys.tmpdir(prefix="moonrun-cache-")
  defer @sys.rmdir(dir, recursive=true) |> ignore
  let path = dir + "/guest.wasm"
  for (value, expected) in [(65, b"A"), (66, b"B")] {
    let source =
      #|(module
      #| (import "spectest" "print_char" (func $print (param i32)))
      #| (memory 1)
      $| (global $counter (mut i32) (i32.const \{value}))
      #| (func (export "_start")
      #|   global.get $counter call $print
      #|   i32.const 0 global.set $counter))
    @sys.write_file(path, @encoder.encode_bytes(@wat.parse(source)))
    for hit in [false, true] {
      let (module_, cached) = @runtime.Module::load_file_cached(
        path,
        cache_dir=dir,
      )
      assert_eq(cached, hit)
      for _ in 0..<2 {
        let output = []
        assert_eq(module_.run(stdout=bytes => output.push(bytes)), Completed)
        assert_eq(output.fold(init=b"", (all, bytes) => all + bytes), expected)
      }
    }
  }
}

///|
async test "cache corruption and write failures do not prevent execution" {
  let dir = @sys.tmpdir(prefix="moonrun-cache-errors-")
  defer @sys.rmdir(dir, recursive=true) |> ignore
  let path = dir + "/guest.wasm"
  @sys.write_file(
    path,
    @encoder.encode_bytes(@wat.parse("(module (func (export \"_start\")))")),
  )
  let (_, hit) = @runtime.Module::load_file_cached(path, cache_dir=dir)
  assert_false(hit)
  guard @sys.readdir(dir).filter(name => name.has_suffix(".cwasm")) is [name] else {
    fail("missing artifact")
  }
  let artifact = dir + "/" + name
  @sys.remove(artifact)
  @sys.write_file(artifact, b"corrupt")
  for (cache_dir, expected) in [(dir, false), (dir, true), (path, false)] {
    let (program, hit) = @runtime.Module::load_file_cached(path, cache_dir~)
    assert_eq(hit, expected)
    assert_eq(program.run(), Completed)
  }
}
