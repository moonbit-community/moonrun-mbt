///|
pub struct HostFs {
  policy : @policy.Policy?
  cwd : String
  priv stdio : @stdio.Stdio
  priv env : Map[String, String]
}

///|
pub fn HostFs::HostFs(
  policy : @policy.Policy?,
  cwd : String,
  stdio : @stdio.Stdio,
  env : Map[String, String],
) -> HostFs {
  { policy, cwd, stdio, env, }
}

///|
pub fn HostFs::resolve(self : HostFs, path : String) -> String {
  @working_directory.resolve_from(self.cwd, path)
}

///|
/// Return the tracked path, native directory handle, and native name for a job.
pub fn HostFs::resolve_at(
  self : HostFs,
  parent : @resource.Resource?,
  path : String,
) -> (String, @sys.Fd, String) raise {
  guard parent is Some(dir) && !@path.Path(path).is_absolute() else {
    let full = self.resolve(path)
    return (full, @sys.invalid_native_fd(), full)
  }
  if self.policy is Some(_) {
    // Authorize and execute the same absolute path, even if the directory moved.
    let full = @working_directory.resolve_from(
      @sys.directory_path(dir.native()),
      path,
    )
    return (full, @sys.invalid_native_fd(), full)
  }
  let full = if dir.path is Some(name) {
    @working_directory.resolve_from(name, path)
  } else {
    path
  }
  (full, dir.native(), path)
}
