///|
priv suberror WasiFailure {
  WasiFailure(Int32)
}

///|
#cfg(platform="windows")
extern "C" fn wasi_handle(fd : Int32) -> @sys.Fd = "wasmoon_windows_fd_handle"

///|
#cfg(not(platform="windows"))
fn wasi_handle(fd : Int32) -> @sys.Fd {
  fd
}

///|
#cfg(platform="windows")
#borrow(path)
extern "C" fn windows_full_path(path : Bytes) -> Bytes = "moonrun_windows_full_path"

///|
#cfg(platform="windows")
fn wasi_absolute(base : String, path : String) -> String raise {
  // Apply DOS path normalization before deriving a descriptor-relative name.
  let absolute = if path.is_empty() {
    base
  } else {
    @working_directory.resolve_from(base, path)
  }
  let result = windows_full_path(@sys.os_path(absolute))
  guard !result.is_empty() else {
    raise WasiFailure(@wasi.Errno::Inval.to_i32())
  }
  @sys.native_text(result)
}

///|
#cfg(not(platform="windows"))
fn wasi_absolute(base : String, path : String) -> String {
  if path.is_empty() {
    base
  } else {
    @working_directory.resolve_from(base, path)
  }
}

///|
fn wasi_live_path(fd : Int32) -> String raise {
  let path = @sys.directory_path(wasi_handle(fd)) catch {
    _ => raise WasiFailure(@wasi.Errno::Acces.to_i32())
  }
  // Match the DOS paths returned by @sys.realpath before comparing directories.
  guard @sys.platform is Windows else { return path }
  if path.strip_prefix("\\\\?\\UNC\\") is Some(share) {
    "\\\\" + share.to_owned()
  } else {
    path.strip_prefix("\\\\?\\").unwrap_or(path[:]).to_owned()
  }
}

///|
fn within_directory(root : String, path : String) -> Bool {
  let sep = @path.sep.to_string()
  path == root ||
  path.has_prefix(if root.has_suffix(sep) { root } else { root + sep })
}

///|
fn Context::wasi_directory(
  self : Context,
  file : @wasi.OpenFile,
) -> String raise {
  guard file.file_type is Directory else {
    raise WasiFailure(@wasi.Errno::NotDir.to_i32())
  }
  guard self.wasi_root is Some(fd) else {
    raise WasiFailure(@wasi.Errno::Badf.to_i32())
  }
  let dir = wasi_live_path(file.native_fd)
  guard within_directory(wasi_live_path(fd), dir) else {
    raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
  }
  dir
}

///|
fn Context::wasi_authorize(
  self : Context,
  policy : @policy.Policy,
  path : String,
  display : String,
  read~ : Bool,
  write~ : Bool,
  system_path? : String,
) -> Unit raise {
  let readable = !read ||
    policy.allows_path(path, read=true, write=false) ||
    (
      !write &&
      system_path is Some(requested) &&
      system_timezone_read(requested, path)
    )
  if !readable || (write && !policy.allows_path(path, read=false, write=true)) {
    self.runtime.stdio.deny(
      if readable {
        "file write"
      } else {
        "file read"
      },
      target=Json::string(display).stringify(),
    ) catch {
      @sys.OSError(_, ..) => raise WasiFailure(@wasi.Errno::Acces.to_i32())
      e => raise e
    }
  }
}

///|
fn wasi_range(mem : @vm.Memory, ptr : Int32, len : Int32) -> Int64 raise {
  let pos = ptr.reinterpret_as_uint().to_int64()
  guard len >= 0 && pos + len.to_int64() <= mem.byte_len() else {
    raise WasiFailure(@wasi.Errno::Fault.to_i32())
  }
  pos
}

///|
fn wasi_guest_path(mem : @vm.Memory, ptr : Int32, len : Int32) -> String raise {
  ignore(wasi_range(mem, ptr, len))
  let path = @utf8.decode(mem.read_bytes(ptr, len)) catch {
    _ => raise WasiFailure(@wasi.Errno::IlSeq.to_i32())
  }
  guard !path.contains_char('\u0000') else {
    raise WasiFailure(@wasi.Errno::Inval.to_i32())
  }
  path
}

///|
fn wasi_realpath(path : String) -> String raise {
  @sys.realpath(path) catch {
    @sys.OSError(_, ..) as e if e.is_ENOENT() =>
      raise WasiFailure(@wasi.Errno::NoEnt.to_i32())
    @sys.OSError(_, ..) as e if e.is_EACCES() =>
      raise WasiFailure(@wasi.Errno::Acces.to_i32())
    @sys.OSError(code, ..) if !(@sys.platform is Windows) =>
      raise WasiFailure(@wasi.native_errno_to_wasi(code))
    _ => raise WasiFailure(@wasi.Errno::IO.to_i32())
  }
}

///|
/// Resolve the lookup once, then authorize and operate on the same parent
/// descriptor and single component. Wasmoon performs the final lookup without
/// following symlinks. Each borrowed parent is closed by the caller.
fn Context::wasi_bind_path(
  self : Context,
  policy : @policy.Policy,
  ctx : @wasi.WasiContext,
  fd : Int32,
  path : String,
  lookup : WasiLookup,
  read~ : Bool,
  write~ : Bool,
) -> (@wasi.OpenFile, String) raise {
  guard ctx.get_file(fd) is Some(file) else {
    raise WasiFailure(@wasi.Errno::Badf.to_i32())
  }
  let base = self.wasi_directory(file)
  let path = if @sys.platform is Windows {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
  let absolute = wasi_absolute(base, path)
  let name = @path.Path(absolute).basename().to_owned()
  let entry = lookup is Entry
  let suffix = path.has_suffix("/") || path.trim_end(chars="/").has_suffix("/.")
  if suffix && entry {
    let resolved = wasi_realpath(absolute) catch {
      WasiFailure(code) if code == @wasi.Errno::NoEnt.to_i32() => ""
      e => raise e
    }
    if !resolved.is_empty() {
      guard within_directory(base, resolved) else {
        raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
      }
      self.wasi_authorize(policy, resolved, absolute, read~, write~)
    }
    if name == "." {
      raise WasiFailure(@wasi.Errno::Inval.to_i32())
    }
  }
  if entry && (path.is_empty() || name is ("" | "." | "..")) {
    raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
  }
  let canonical = if lookup is Follow || name is ("" | "." | "..") {
    wasi_realpath(absolute) catch {
      WasiFailure(code) if code == @wasi.Errno::NoEnt.to_i32() &&
        !(name is ("" | "." | "..")) => {
        // A missing final component can be created. A dangling link cannot.
        if (@sys.kind(absolute, follow_symlink=false) catch {
            _ => @sys.Kind::Unknown
          })
          is SymLink {
          raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
        }
        wasi_realpath(@path.Path(absolute).dirname().to_string()) +
        @path.sep.to_string() +
        name
      }
      e => raise e
    }
  } else {
    wasi_realpath(@path.Path(absolute).dirname().to_string()) +
    @path.sep.to_string() +
    name
  }
  let canonical = @path.Path(canonical).normalize().to_string()
  guard within_directory(base, canonical) else {
    raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
  }
  // Wasmoon's pathname ABI encodes Unicode. Do not substitute a different
  // native name when a resolved symlink target is outside that encoding.
  if canonical.iter().any(c => c.to_int().is_surrogate()) {
    raise WasiFailure(@wasi.Errno::IlSeq.to_i32())
  }
  let (parent, leaf) = if canonical == base {
    (base, ".")
  } else {
    (
      @path.Path(canonical).dirname().to_string(),
      @path.Path(canonical).basename().to_owned(),
    )
  }
  let relative = parent[base.length():]
    .trim_start(chars=@path.sep.to_string())
    .to_owned()
  let relative = if @sys.platform is Windows {
    relative.replace_all(old="\\", new="/")
  } else {
    relative
  }
  guard @wasi.native_open_parent_beneath(file.native_fd, relative)
    is Some(pinned) else {
    raise WasiFailure(@wasi.native_last_errno_to_wasi())
  }
  errdefer ignore(@wasi.native_close(pinned))
  let actual = wasi_live_path(pinned)
  guard actual == parent else {
    raise WasiFailure(@wasi.Errno::NotCapable.to_i32())
  }
  self.wasi_authorize(
    policy,
    canonical,
    if lookup is (Follow | OpenNoFollow) {
      path
    } else {
      absolute
    },
    read~,
    write~,
    system_path?=if lookup is (Follow | OpenNoFollow) {
      Some(absolute)
    } else {
      None
    },
  )
  if path.has_suffix("/") && leaf != "." {
    // Retain the directory requirement without passing a trailing separator
    // to the final no-follow syscall.
    if @wasi.native_fstat_beneath(pinned, leaf, 0) is Some(stat) &&
      stat.filetype != 3 {
      raise WasiFailure(
        if stat.filetype == 7 {
          @wasi.Errno::NotCapable.to_i32()
        } else {
          @wasi.Errno::NotDir.to_i32()
        },
      )
    }
  }
  ({ ..file, native_fd: pinned, host_path: parent, }, leaf)
}

///|
priv enum WasiLookup {
  Follow
  NoFollow
  OpenNoFollow
  Entry
}

///|
fn Context::wasi_path_call(
  self : Context,
  policy : @policy.Policy,
  ctx : @wasi.WasiContext,
  mem : @vm.Memory,
  name : String,
  args : Array[@wasm.Value],
) -> Int32 raise {
  fn arg(i : Int32) -> Int32 raise {
    i32(args[i])
  }
  fn path(i : Int32) -> String raise {
    wasi_guest_path(mem, arg(i), arg(i + 1))
  }
  // Use private argument storage so translated names never overwrite guest
  // memory. The projected descriptors carry the caller's original rights.
  let projected = @wasi.WasiContext()
  let scratch = self.wasi_scratch.unwrap_or_else(() => {
    let memory = @vm.Memory::Memory(1, Some(2))
    self.wasi_scratch = Some(memory)
    memory
  })
  let mut next = 64 // room for the largest result structure (filestat)
  fn put(text : String) -> (Int32, Int32) raise {
    let bytes = @utf8.encode(text)
    guard bytes.length() <= 65536 - next else {
      raise WasiFailure(@wasi.Errno::NameTooLong.to_i32())
    }
    let ptr = next
    scratch.init_data_at(ptr.to_int64(), bytes)
    next += bytes.length()
    (ptr, bytes.length())
  }
  let parents : Array[Int32] = []
  defer (for fd in parents {
    ignore(@wasi.native_close(fd))
  })
  fn bind(
    fd : Int32,
    text : String,
    read : Bool,
    write : Bool,
    lookup : WasiLookup,
  ) -> (Int32, Int32, Int32) raise {
    let (dir, leaf) = self.wasi_bind_path(
      policy,
      ctx,
      fd,
      text,
      lookup,
      read~,
      write~,
    )
    parents.push(dir.native_fd)
    let (p, n) = put(leaf)
    (projected.alloc_fd(dir), p, n)
  }
  match name {
    "path_open" => {
      let out = wasi_range(mem, arg(8), 4)
      let flags = arg(1)
      let oflags = arg(4)
      let rights = i64(args[5])
      let fdflags = arg(7)
      guard flags is (0 | 1) else { return @wasi.Errno::Inval.to_i32() }
      let dir = (oflags & 2) != 0
      let wants_write = (rights & @wasi.right_fd_write) != 0L
      let read = dir ||
        !wants_write ||
        (rights & (@wasi.right_fd_read | @wasi.right_fd_filestat_get)) != 0L
      let metadata_write = @wasi.right_fd_filestat_set_size |
        @wasi.right_fd_filestat_set_times |
        @wasi.right_fd_allocate
      let write = !dir &&
        (
          wants_write ||
          (oflags & 13) != 0 ||
          (fdflags & 1) != 0 ||
          (rights & metadata_write) != 0L
        )
      let text = path(2)
      let (fd, p, n) = bind(
        arg(0),
        text,
        read,
        write,
        if flags == 1 {
          Follow
        } else {
          OpenNoFollow
        },
      )
      let append = (fdflags & 1) != 0
      let truncate = (oflags & 8) != 0
      let create = (oflags & 5) != 0
      if truncate && (append || (!wants_write && !create)) {
        return @wasi.Errno::Inval.to_i32()
      }
      if text.has_suffix("/") && create && !dir {
        return @wasi.Errno::IsDir.to_i32()
      }
      let oflags = if (oflags & 4) != 0 { oflags | 1 } else { oflags }
      let result = @wasi.path_open(
        projected,
        scratch,
        fd,
        0,
        p,
        n,
        oflags,
        rights,
        i64(args[6]),
        fdflags,
        0,
      )
      if result == 0 {
        let file = projected.get_file(scratch.read_i32(0)).unwrap()
        mem.store_i32_at(out, ctx.alloc_fd(file))
      }
      result
    }
    "path_rename" | "path_link" => {
      let link = name == "path_link"
      let start = if link { 2 } else { 1 }
      let (a, p, n) = bind(arg(0), path(start), link, true, Entry)
      let (b, q, m) = bind(arg(start + 2), path(start + 3), false, true, Entry)
      if link {
        @wasi.path_link_impl(projected, scratch, a, arg(1), p, n, b, q, m)
      } else {
        @wasi.path_rename_impl(projected, scratch, a, p, n, b, q, m)
      }
    }
    "path_symlink" => {
      let (p, n) = put(path(0))
      let (fd, q, m) = bind(arg(2), path(3), false, true, Entry)
      @wasi.path_symlink_impl(projected, scratch, p, n, fd, q, m)
    }
    "path_create_directory" | "path_remove_directory" | "path_unlink_file" => {
      let (fd, p, n) = bind(arg(0), path(1), false, true, Entry)
      match name {
        "path_create_directory" =>
          @wasi.path_create_directory(projected, scratch, fd, p, n)
        "path_remove_directory" =>
          @wasi.path_remove_directory_impl(projected, scratch, fd, p, n)
        _ => @wasi.path_unlink_file_impl(projected, scratch, fd, p, n)
      }
    }
    "path_readlink" => {
      let capacity = arg(4)
      let out = wasi_range(mem, arg(3), capacity)
      let used = wasi_range(mem, arg(5), 4)
      let (fd, p, n) = bind(arg(0), path(1), true, false, NoFollow)
      // A native symlink target fits into a WASI page on all supported hosts.
      guard scratch.byte_len() > 65536L || scratch.grow(1) >= 0 else {
        return @wasi.Errno::NoMem.to_i32()
      }
      let result = @wasi.path_readlink_impl(
        projected,
        scratch,
        fd,
        p,
        n,
        65536,
        @cmp.minimum(capacity, 65536),
        0,
      )
      if result == 0 {
        let len = scratch.read_i32(0)
        mem.init_data_at(out, scratch.read_bytes(65536, len))
        mem.store_i32_at(used, len)
      }
      result
    }
    "path_filestat_get" | "path_filestat_set_times" => {
      let flags = arg(1)
      guard flags is (0 | 1) else { return @wasi.Errno::Inval.to_i32() }
      let read = name == "path_filestat_get"
      let (fd, p, n) = bind(
        arg(0),
        path(2),
        read,
        !read,
        if flags == 1 {
          Follow
        } else {
          NoFollow
        },
      )
      if read {
        let out = wasi_range(mem, arg(4), 64)
        let result = @wasi.path_filestat_get_impl(
          projected, scratch, fd, 0, p, n, 0,
        )
        if result == 0 {
          mem.init_data_at(out, scratch.read_bytes(0, 64))
        }
        result
      } else {
        @wasi.path_filestat_set_times_impl(
          projected,
          scratch,
          fd,
          0,
          p,
          n,
          i64(args[4]),
          i64(args[5]),
          arg(6),
        )
      }
    }
    _ => @wasi.Errno::NoSys.to_i32()
  }
}
