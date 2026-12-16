///|
pub fn open(
  filesystem : @filesystem.HostFs,
  requested : String,
  access : Int32,
  create : Int32,
  append : Bool,
  sync : Int32,
  permission : Int32,
  request : Int32,
  capacity : Int32,
  parent~ : @resource.Resource? = None,
) -> @resource.Task raise {
  let (path, directory, name) = filesystem.resolve_at(parent, requested)
  let append = append && access is (1 | 2)
  filesystem.authorize_path(
    path,
    requested~,
    read=access is (0 | 2 | 3),
    write=access is (1 | 2) || create != 0,
  )
  if (request & -14) != 0 {
    filesystem.authorize_path(path, requested~)
  }
  ignore(@native_jobs.stat_length(request, capacity))
  guard access >= 0 &&
    access <= 3 &&
    create >= 0 &&
    create <= 4 &&
    sync >= 0 &&
    sync <= 2 else {
    raise @sys.OSError(
      if @sys.platform is Windows {
        87
      } else {
        22
      },
      context="open options",
    )
  }
  let operation = @sys.open_job(
    name,
    access,
    create,
    append,
    sync,
    permission,
    request,
    capacity,
    parent=directory,
  )
  @resource.Task(operation, publish=() => {
    let result = @resource.result(operation)
    if result.ret >= 0 {
      let fd = operation.take_fd()
      let resource = if access == 3 && @sys.platform is Windows {
        @resource.Resource(Watcher({ fd, files: Map([]), }), path~)
      } else {
        @resource.Resource(File(@sys.File::adopt(fd)), append~, path~)
      }
      result.opened = Some(resource)
    }
    result
  })
}
