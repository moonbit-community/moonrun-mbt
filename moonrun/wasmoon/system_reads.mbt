///|
fn listed_timezone(path : String) -> Bool {
  if path == "/etc/localtime" || within_directory("/usr/share/zoneinfo", path) {
    return true
  }
  guard @sys.platform is MacOS else { return false }
  if path == "/private/etc/localtime" ||
    within_directory("/usr/share/zoneinfo.default", path) {
    return true
  }
  let path = path
    .strip_prefix("/private/")
    .unwrap_or_else(() => path[:].trim_start(chars="/"))
    .to_owned()
  if within_directory("var/db/timezone/zoneinfo", path) {
    return true
  }
  guard path.strip_prefix("var/db/timezone/tz/") is Some(rest) &&
    rest.find("/") is Some(slash) &&
    slash > 0 else {
    return false
  }
  within_directory("zoneinfo", rest[slash + 1:].to_owned())
}

///|
/// Follow every link in the installed timezone tree. Checking only the first
/// and last names would also grant a route through user-controlled aliases.
fn system_timezone_read(requested : String, resolved : String) -> Bool {
  guard !(@sys.platform is Windows) &&
    !requested.split("/").any(p => p == "..") &&
    listed_timezone(resolved) else {
    return false
  }
  let mut path = @path.Path(requested).normalize().to_string()
  for _ in 0..<=40 {
    guard listed_timezone(path) else { return false }
    let parts = path.split("/").filter(s => !s.is_empty()).collect()
    let mut prefix = ""
    let mut expanded = false
    for i, part in parts {
      let parent = prefix
      prefix += "/" + part.to_owned()
      let kind = @sys.kind(prefix, follow_symlink=false) catch {
        _ => return false
      }
      if kind is SymLink {
        // POSIX ignores dirfd for absolute names.
        guard @wasi.native_readlinkat(-1, prefix, 65536) is Some(link) else {
          return false
        }
        let mut base = parent
        let mut target = link[:]
        while target.has_prefix("../") {
          base = @path.Path(base).dirname().to_string()
          target = target[3:]
        }
        if target.split("/").any(p => p == "..") {
          return false
        }
        let target = if link.has_prefix("/") {
          link
        } else {
          base + "/" + target.to_owned()
        }
        path = @path.Path(
            [target, ..parts[i + 1:].map(p => p.to_owned())].join("/"),
          )
          .normalize()
          .to_string()
        expanded = true
        break
      }
      if i == parts.length() - 1 {
        return kind is Regular && prefix == resolved
      }
    }
    if !expanded {
      return false
    }
  }
  false
}
