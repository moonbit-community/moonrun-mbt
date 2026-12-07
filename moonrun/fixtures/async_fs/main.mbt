///|
async fn main {
  let directory = @env.args()[1]
  let file = directory + "/hello"
  @fs.write_binary(file, b"hello\x00world\xff")
  let data = @fs.read_binary(file)
  assert_eq(data, b"hello\x00world\xff")
  assert_eq(@fs.file_size(file), 12L)
  assert_eq(@fs.kind(file), Regular)
  assert_eq(@fs.readdir(directory), ["hello"])
  @fs.rename(file, directory + "/renamed")
  @fs.remove(directory + "/renamed")
  let original = directory + "/original"
  let moved = directory + "/moved"
  @fs.mkdir(original)
  {
    let dir = @fs.opendir(original)
    defer dir.close()
    @fs.rename(original, moved)
    let child = dir.open("child", mode=WriteOnly, create_mode=CreateNew)
    child.write(b"relative")
    child.close()
    assert_eq(@fs.read_binary(moved + "/child"), b"relative")
    dir.remove("child")
  }
  @fs.remove(moved)
  @stdio.stdout.write(b"async filesystem passed\n")
}
