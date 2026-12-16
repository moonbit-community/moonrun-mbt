///|
pub fn HostFs::authorize_path(
  self : HostFs,
  path : String,
  read~ : Bool = true,
  write~ : Bool = false,
  entry~ : Bool = false,
  requested? : String,
) -> Unit raise {
  if self.policy is Some(policy) {
    let canonical = @policy.policy_path(path, entry)
    let target = requested.unwrap_or(path)
    if read &&
      !(canonical is Some(full) &&
      policy.allows_path(full, read=true, write=false)) {
      self.stdio.deny("file read", target~)
    }
    if write &&
      !(canonical is Some(full) &&
      policy.allows_path(full, read=false, write=true)) {
      self.stdio.deny("file write", target~)
    }
  }
}

///|
pub fn HostFs::authorize_at(
  self : HostFs,
  path : String,
  parent : @resource.Resource?,
  follow : Bool,
) -> Unit raise {
  if self.policy is None {
    return
  }
  let resolved = if @path.Path(path).is_absolute() || parent is None {
    self.resolve(path)
  } else {
    guard parent is Some(parent) && parent.path is Some(directory) else {
      self.stdio.deny("file read", target="<untracked resource>")
      return
    }
    @working_directory.resolve_from(directory, path)
  }
  self.authorize_path(resolved, entry=!follow, requested=path)
}

///|
pub fn HostFs::authorize_resource(
  self : HostFs,
  fd : @resource.Resource,
  write : Bool,
) -> Unit raise {
  if self.policy is None {
    return
  }
  guard fd.path is Some(path) else {
    self.stdio.deny(
      if write {
        "file write"
      } else {
        "file read"
      },
      target="<untracked resource>",
    )
    return
  }
  self.authorize_path(path, read=!write, write~)
}
