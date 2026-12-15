///|
test "JIT cache follows platform roots and an explicit opt-out" {
  let env = {
    "HOME": "/home/test",
    "LOCALAPPDATA": "C:/Users/test/AppData/Local",
  }
  let get = key => env.get(key)
  assert_eq(
    cache_location(MacOS, get),
    Some("/home/test/Library/Caches/moonrun-jit"),
  )
  assert_eq(
    cache_location(Windows, get),
    Some("C:/Users/test/AppData/Local/moonrun-jit"),
  )
  assert_eq(cache_location(Linux, get), Some("/home/test/.cache/moonrun-jit"))
  env["XDG_CACHE_HOME"] = "/data/cache"
  assert_eq(cache_location(Linux, get), Some("/data/cache/moonrun-jit"))
  env["XDG_CACHE_HOME"] = "relative"
  env["HOME"] = ""
  assert_eq(cache_location(Linux, get), None)
  env["MOONRUN_JIT_CACHE_DIR"] = "/custom"
  assert_eq(cache_location(MacOS, get), Some("/custom"))
  env["MOONRUN_JIT_CACHE_DIR"] = ""
  assert_eq(cache_location(MacOS, get), Some(""))
}

///|
async test "JIT cache requires a usable private directory" {
  let dir = @sys.tmpdir(prefix="moonrun-cache-dir-")
  defer @sys.rmdir(dir, recursive=true) |> ignore
  assert_eq(jit_cache_directory(""), None)
  assert_eq(jit_cache_directory("relative"), None)
  @sys.write_file(dir + "/file", b"")
  assert_eq(jit_cache_directory(dir + "/file"), None)
  let path = dir + "/nested/cache"
  assert_true(jit_cache_directory(path) is Some(_))
  assert_true(jit_cache_directory(path) is Some(_))
  if @sys.platform is (Linux | MacOS) {
    @sys.symlink(target=path, dir + "/link")
    assert_eq(jit_cache_directory(dir + "/link/"), None)
    @sys.chmod(path, 0o777)
    assert_eq(jit_cache_directory(path), None)
  }
}

///|
async test "cache cleanup only removes Wasmoon artifacts" {
  let dir = @sys.tmpdir(prefix="moonrun-cache-trim-")
  defer @sys.rmdir(dir, recursive=true) |> ignore
  let file = "\{dir}/v14-\{String::make(64, 'a')}.cwasm"
  @sys.write_file(file, b"123")
  @sys.write_file(file + ".func", b"456")
  @sys.write_file(dir + "/other.cwasm", b"other")
  trim_jit_cache(dir, 6L)
  assert_eq(@sys.readdir(dir).length(), 3)
  trim_jit_cache(dir, 3L)
  assert_eq(@sys.readdir(dir).length(), 2)
  trim_jit_cache(dir, 0L)
  assert_eq(@sys.readdir(dir), ["other.cwasm"])
}
