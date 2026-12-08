///|
pub fn policy_path(path : String, entry : Bool) -> String? {
  let parts : Array[String] = []
  let mut current = path
  if entry {
    parts.push(@path.Path(current).basename().to_owned())
    current = @path.Path(current).dirname().to_string()
  }
  for ;; {
    let canonical = Some(@sys.realpath(current)) catch {
      @sys.OSError(_, ..) as error if error.is_ENOENT() => None
      _ => return None
    }
    if canonical is Some(canonical) {
      let mut result = canonical
      for i = parts.length() - 1; i >= 0; i = i - 1 {
        result = @working_directory.resolve_from(result, parts[i])
      }
      return Some(@path.Path(result).normalize().to_string())
    }
    let parent = @path.Path(current).dirname().to_string()
    if parent == current || current.is_empty() {
      return None
    }
    parts.push(@path.Path(current).basename().to_owned())
    current = parent
  }
}

///|
priv enum FileRule {
  Any
  Root(String)
  Glob(
    base~ : String,
    pattern~ : String,
    exclude~ : Bool,
    matcher~ : @regexp.Regexp,
  )
}

///|
fn file_rules(value : Json?, source : String) -> Array[FileRule] raise {
  guard value is Some(value) else { return [] }
  guard value is Array(values) else {
    raise Failure("expected a filesystem rule list")
  }
  values.map(rule => {
    match rule {
      String("*") => Any
      String(path) =>
        Root(@sys.realpath(@working_directory.resolve_from(source, path)))
      _ => {
        let fields = policy_fields(rule, ["glob"])
        guard fields.get("glob") is Some(String(glob)) else {
          raise Failure("expected a filesystem glob")
        }
        let exclude = glob.has_prefix("!")
        let text = if exclude { glob[1:].to_owned() } else { glob }
        let windows = @sys.platform is Windows
        let text = if windows {
          text.replace_all(old="\\", new="/")
        } else {
          text
        }
        let root = if windows {
          @working_directory.windows_root(text).to_owned()
        } else if text.has_prefix("/") {
          "/"
        } else {
          ""
        }
        if windows &&
          !root.is_empty() &&
          !transfer_absolute_root(root.replace_all(old="/", new="\\"), true) {
          raise Failure("filesystem glob requires a fully qualified root")
        }
        let mut base = if root.is_empty() { source } else { root }
        let parts : Array[String] = []
        for part in text[root.length():].split("/") {
          if part == "." || part.is_empty() {
            continue
          }
          if part == ".." && parts.is_empty() {
            base += "/.."
          } else {
            parts.push(part.to_owned())
          }
        }
        FileRule::glob(@sys.realpath(base), parts.join("/"), exclude)
      }
    }
  })
}

///|
fn relative_to_root(root : String, path : String) -> StringView? {
  if path == root {
    return Some("")
  }
  let sep = @path.sep.to_string()
  path[:].strip_prefix(if root.has_suffix(sep) { root } else { root + sep })
}

///|
fn policy_root_contains(roots : Array[FileRule], path : String) -> Bool {
  let mut granted = false
  for rule in roots {
    match rule {
      Any => granted = true
      Root(base) =>
        if relative_to_root(base, path) is Some(_) {
          granted = true
        }
      Glob(base~, exclude~, matcher~, ..) =>
        if relative_to_root(base, path) is Some(relative) {
          let candidate = if @sys.platform is Windows {
            relative.to_owned().replace_all(old="\\", new="/")
          } else {
            relative.to_owned()
          }
          // globset operates on encoded bytes even for '?' and character classes.
          let bytes = StringBuilder()
          for
            byte in (if @sys.platform is Windows {
              @utf8.encode(candidate)
            } else {
              @sys.native_bytes(candidate)
            }) {
            bytes.write_char(byte.to_int().unsafe_to_char())
          }
          if matcher.execute(bytes.to_string()).matched() {
            if exclude {
              return false
            }
            granted = true
          }
        }
    }
  }
  granted
}

///|
pub fn Policy::allows_path(
  self : Policy,
  path : String,
  read~ : Bool,
  write~ : Bool,
) -> Bool {
  self.groups.all(group => {
    (!read || policy_root_contains(group.read, path)) &&
    (!write || policy_root_contains(group.write, path))
  })
}
