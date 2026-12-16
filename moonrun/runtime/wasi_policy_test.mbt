///|
test "WASI opens and directory operations use filesystem grants" {
  let cwd = @sys.tmpdir(prefix="moonrun-wasi-grants-")
  defer @sys.rmdir(cwd, recursive=true) |> ignore
  @sys.mkdir(cwd + "/docs")
  @sys.write_file(cwd + "/docs/page", b"ok")
  @sys.write_file(cwd + "/notes", b"keep")
  let policy = @runtime.Policy::from_json(
    "{\"fs\":{\"read\":[\"docs\"],\"write\":[\"docs\"]}}",
    source_dir=cwd,
  )
  let source =
    #|(module
    #| (import "wasi_snapshot_preview1" "path_open" (func $open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
    #| (import "wasi_snapshot_preview1" "path_rename" (func $rename (param i32 i32 i32 i32 i32 i32) (result i32)))
    #| (import "wasi_snapshot_preview1" "fd_readdir" (func $list (param i32 i32 i32 i64 i32) (result i32)))
    #| (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
    #| (memory (export "memory") 1)
    #| (data (i32.const 0) "docs/pagedocs/donenotesdocs")
    #| (func (export "_start")
    #|   (if (call $open (i32.const 3) (i32.const 1) (i32.const 0) (i32.const 9) (i32.const 0) (i64.const 2) (i64.const 0) (i32.const 0) (i32.const 32)) (then unreachable))
    #|   (if (i32.ne (call $open (i32.const 3) (i32.const 0) (i32.const 18) (i32.const 5) (i32.const 8) (i64.const 64) (i64.const 0) (i32.const 0) (i32.const 36)) (i32.const 2)) (then unreachable))
    #|   (if (i32.ne (call $rename (i32.const 3) (i32.const 0) (i32.const 9) (i32.const 3) (i32.const 18) (i32.const 5)) (i32.const 2)) (then unreachable))
    #|   (if (call $rename (i32.const 3) (i32.const 0) (i32.const 9) (i32.const 3) (i32.const 9) (i32.const 9)) (then unreachable))
    #|   (i32.store (i32.const 40) (i32.const 64))
    #|   (i32.store (i32.const 44) (i32.const 2))
    #|   (if (call $read (i32.load (i32.const 32)) (i32.const 40) (i32.const 1) (i32.const 48)) (then unreachable))
    #|   (if (i32.ne (i32.load16_u (i32.const 64)) (i32.const 0x6b6f)) (then unreachable))
    #|   (if (i32.ne (call $list (i32.const 3) (i32.const 80) (i32.const 128) (i64.const 0) (i32.const 48)) (i32.const 2)) (then unreachable))
    #|   (if (call $open (i32.const 3) (i32.const 1) (i32.const 23) (i32.const 4) (i32.const 2) (i64.const 16384) (i64.const 0) (i32.const 0) (i32.const 36)) (then unreachable))
    #|   (if (call $list (i32.load (i32.const 36)) (i32.const 80) (i32.const 128) (i64.const 0) (i32.const 48)) (then unreachable))))
  let mut diagnostics = b""
  assert_eq(
    compile(source).run(cwd~, policy~, stderr=bytes => diagnostics += bytes),
    Completed,
  )
  assert_true(
    @utf8.decode(diagnostics).has_prefix(
      "Sandbox policy blocked file write: \"notes\"\n",
    ),
  )
  assert_eq(@sys.read_file(cwd + "/docs/done"), b"ok")
  assert_eq(@sys.read_file(cwd + "/notes"), b"keep")
}

///|
test "WASI directory rights follow the live directory after a host rename" {
  let cwd = @sys.tmpdir(prefix="moonrun-wasi-dir-")
  defer @sys.rmdir(cwd, recursive=true) |> ignore
  @sys.mkdir(cwd + "/docs")
  @sys.write_file(cwd + "/docs/a", b"original")
  let policy = @runtime.Policy::from_json(
    "{\"fs\":{\"read\":[\"docs\"]}}",
    source_dir=cwd,
  )
  let source =
    #|(module
    #| (import "wasi_snapshot_preview1" "path_open" (func $open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
    #| (import "wasi_snapshot_preview1" "fd_readdir" (func $list (param i32 i32 i32 i64 i32) (result i32)))
    #| (import "spectest" "print_char" (func $move (param i32)))
    #| (memory (export "memory") 1)
    #| (data (i32.const 0) "docsa")
    #| (func (export "_start")
    #|   (if (call $open (i32.const 3) (i32.const 1) (i32.const 0) (i32.const 4) (i32.const 2) (i64.const 24576) (i64.const 2) (i32.const 0) (i32.const 8)) (then unreachable))
    #|   (call $move (i32.const 42))
    #|   (if (i32.ne (call $list (i32.load (i32.const 8)) (i32.const 64) (i32.const 200) (i64.const 0) (i32.const 16)) (i32.const 2)) (then unreachable))
    #|   (if (i32.ne (call $open (i32.load (i32.const 8)) (i32.const 1) (i32.const 4) (i32.const 1) (i32.const 0) (i64.const 2) (i64.const 0) (i32.const 0) (i32.const 16)) (i32.const 2)) (then unreachable))))
  assert_eq(
    compile(source).run(cwd~, policy~, stdout=_ => {
      try {
        @sys.rename(cwd + "/docs", cwd + "/archive")
        @sys.mkdir(cwd + "/docs")
        @sys.write_file(cwd + "/docs/a", b"replaced")
      } catch {
        e => abort("\{e}")
      }
    }),
    Completed,
  )
}

///|
test "WASI can read installed timezone data with an empty policy" {
  if @sys.platform is Windows || !@sys.exists("/usr/share/zoneinfo/UTC") {
    return
  }
  let source =
    #|(module
    #| (import "wasi_snapshot_preview1" "path_open" (func $open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
    #| (memory (export "memory") 1)
    #| (data (i32.const 0) "UTC")
    #| (func (export "_start")
    #|   (if (call $open (i32.const 3) (i32.const 1) (i32.const 0) (i32.const 3) (i32.const 0) (i64.const 2) (i64.const 0) (i32.const 0) (i32.const 8)) (then unreachable))))
  assert_eq(
    compile(source).run(
      cwd="/usr/share/zoneinfo",
      policy=@runtime.Policy::from_json("{}"),
    ),
    Completed,
  )
}
