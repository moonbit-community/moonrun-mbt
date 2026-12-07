///|
async fn main {
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @async.sleep(20)
      @stdio.stdout.write(b"later\n")
    })
    @async.sleep(1)
    @stdio.stdout.write(b"earlier\n")
  })
}
