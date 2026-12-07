///|
pub(all) enum ResourceOperation {
  Stat
  Sync
  Lock
}

///|
pub fn resource_job(
  filesystem : @filesystem.HostFs,
  fd : @resource.Resource,
  operation : ResourceOperation,
  value : Int32,
  capacity : Int32,
) -> @resource.Task raise {
  if operation is Stat {
    let length = @native_jobs.stat_length(value, capacity)
    if fd.owner is Standard(_, native) {
      if native == @sys.invalid_native_fd() {
        // Callback streams expose pipe semantics without a kernel descriptor.
        let kind = value & 1
        let data = FixedArray::make(length, b'\x00')
        data[0] = length.to_byte()
        data[4] = kind.to_byte()
        if kind != 0 {
          data[8] = b'\x05'
        }
        return @resource.Task::ready({
          ret: 0,
          errno: 0,
          data: Bytes::from_array(data),
          opened: None,
        })
      }
    }
    if !(fd.owner is Standard(_, _) && value == 1) {
      filesystem.authorize_resource(fd, false)
    }
    @resource.Task(@sys.fstat_job(fd.native(), value, capacity))
  } else {
    guard fd.owner is File(_) else {
      raise @sys.OSError(@sys.bad_fd_errno, context="file job")
    }
    if operation is Lock && value != 0 {
      filesystem.authorize_resource(fd, true)
    }
    @resource.Task(
      @sys.file_job(if operation is Sync { 14 } else { 15 }, fd.native(), value),
    )
  }
}
