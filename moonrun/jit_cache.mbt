///|
#borrow(path)
extern "C" fn private_cache_directory(path : Bytes) -> Bool = "moonrun_cli_cache_directory"

///|
fn cache_location(
  platform : @sys.Platform,
  get : (String) -> String?,
) -> String? {
  if get("MOONRUN_JIT_CACHE_DIR") is Some(dir) {
    return Some(dir)
  }
  if platform is Windows {
    guard get("LOCALAPPDATA") is Some(base) && !base.is_empty() else {
      return None
    }
    return Some("\{base}/moonrun-jit")
  }
  if platform is Linux &&
    get("XDG_CACHE_HOME") is Some(base) &&
    base.has_prefix("/") {
    return Some("\{base}/moonrun-jit")
  }
  guard get("HOME") is Some(home) && home.has_prefix("/") else { return None }
  if platform is MacOS {
    Some("\{home}/Library/Caches/moonrun-jit")
  } else {
    Some("\{home}/.cache/moonrun-jit")
  }
}

///|
async fn jit_cache_directory(path : String) -> String? noraise {
  guard @path.Path(path).is_absolute() else { return None }
  let dir = @path.Path(path)
    .normalize()
    .to_string()
    .trim_end(chars=if @sys.platform is Windows { "/\\" } else { "/" })
    .to_owned()
  guard !dir.is_empty() && @path.Path(dir).is_absolute() else { return None }
  try {
    @fs.mkdir(dir, permission=0o700, recursive=true, allow_existing=true)
    if private_cache_directory(@sys.os_path(dir)) {
      Some(dir)
    } else {
      None
    }
  } catch {
    _ => None
  }
}

///|
async fn load_cli_program(
  path : String,
  policy : @runtime.Policy?,
) -> @runtime.Module {
  // A nested moonrun's stderr may be part of the guest's output protocol.
  let trace = @env.get_env_var("MOONRUN_JIT_CACHE_TRACE") == Some("1")
  if trace {
    @env.unset_env_var("MOONRUN_JIT_CACHE_TRACE")
  }
  guard policy is None &&
    cache_location(@sys.platform, @env.get_env_var) is Some(root) &&
    jit_cache_directory(root) is Some(dir) else {
    return @runtime.Module::load_file(path)
  }
  let (program, hit) = @runtime.Module::load_file_cached(path, cache_dir=dir)
  if trace {
    @sys.stderr.write(if hit { "JIT cache hit\n" } else { "JIT cache miss\n" })
  }
  // Sample one in 32 misses to avoid scanning the directory on every write.
  if !hit && @env.rand(1) is Some(bytes) && bytes[0] < b'\x08' {
    trim_jit_cache(dir, 1024L * 1024L * 1024L) catch {
      _ => ()
    }
  }
  program
}

///|
// Only collect Wasmoon's versioned digest filenames, including function entries.
fn is_cache_artifact(name : String) -> Bool {
  let stem = name.strip_suffix(".func").unwrap_or(name[:])
  guard stem.strip_suffix(".cwasm") is Some(key) &&
    key.split_once("-") is Some((version, digest)) else {
    return false
  }
  version.has_prefix("v") &&
  version.length() > 1 &&
  version[1:].all(c => c.is_ascii_digit()) &&
  digest.length() == 64 &&
  digest.all(c => c.is_ascii_hexdigit())
}

///|
async fn trim_jit_cache(dir : String, budget : Int64) -> Unit {
  let entries = []
  let mut total = 0L
  for name in @fs.readdir(dir) {
    guard is_cache_artifact(name) else { continue }
    let path = "\{dir}/\{name}"
    // Another runner may have already removed or replaced this entry.
    try {
      guard @fs.kind(path, follow_symlink=false) is Regular else { continue }
      let size = @fs.file_size(path)
      entries.push((@fs.mtime(path), path, size))
      total += size
    } catch {
      _ => ()
    }
  }
  guard total > budget else { return }
  entries.sort_by_key(entry => entry.0)
  for (_, path, size) in entries {
    @fs.remove(path) catch {
      _ => continue
    }
    total -= size
    if total <= budget {
      break
    }
  }
}
