///|
/// Unix environment strings can contain arbitrary non-NUL bytes. Represent each
/// malformed byte as an unpaired low surrogate (surrogateescape) in the shared
/// environment map. Valid Unicode keys keep the same spelling as the legacy API.
pub fn native_text(bytes : BytesView) -> String raise OSError {
  if platform is Windows {
    guard bytes.length() % 2 == 0 else {
      raise OSError(87, context="native string")
    }
    let out = StringBuilder()
    for i = 0; i < bytes.length(); i = i + 2 {
      out.write_char(
        (bytes[i].to_int() | (bytes[i + 1].to_int() << 8)).unsafe_to_char(),
      )
    }
    return out.to_string()
  }
  unix_text(bytes)
}

///|
fn unix_text(bytes : BytesView) -> String {
  @utf8.decode(bytes) catch {
    _ => {
      let out = StringBuilder()
      for i = 0; i < bytes.length(); {
        let byte = bytes[i].to_int()
        let width = match byte {
          0..<128 => 1
          194..<=223 => 2
          224..<=239 => 3
          240..<=244 => 4
          _ => 0
        }
        if width > 0 && width <= bytes.length() - i {
          let piece = @utf8.decode(bytes[i:i + width]) catch { _ => "" }
          if !piece.is_empty() {
            out.write_string(piece)
            continue i + width
          }
        }
        out.write_char((0xdc00 + byte).unsafe_to_char())
        continue i + 1
      }
      out.to_string()
    }
  }
}

///|
pub fn native_bytes(text : String) -> Bytes {
  if platform is Windows {
    return @utf16.encode(text)
  }
  let out = @buffer.Buffer()
  for c in text {
    if c.to_int() is (0xdc80..<=0xdcff) {
      out.write_byte(c.to_int().to_byte())
    } else {
      out.write_char_utf8(c)
    }
  }
  out.to_bytes()
}

///|
#cfg(not(platform="windows"))
extern "C" fn native_entries() -> FixedArray[Bytes] = "moonbit_rt_get_env_vars"

///|
#cfg(not(platform="windows"))
pub fn inherited_environment() -> Map[String, String] {
  let entries = native_entries()
  let env = Map([])
  for i = 0; i < entries.length(); i = i + 2 {
    // Every byte sequence is a valid Unix native string.
    env[unix_text(entries[i])] = unix_text(entries[i + 1])
  }
  env
}

///|
#cfg(platform="windows")
extern "C" fn wide_entries() -> FixedArray[String] = "moonbit_rt_get_env_vars"

///|
#cfg(platform="windows")
pub fn inherited_environment() -> Map[String, String] {
  let entries = wide_entries()
  let env = Map([])
  for i = 0; i < entries.length(); i = i + 2 {
    env[entries[i]] = entries[i + 1]
  }
  env
}

///|
/// Convert a native string for an interface that expects lossy Unicode.
pub fn native_display(text : String) -> String {
  if !text.iter().any(c => c.to_int().is_surrogate()) {
    return text
  }
  let bytes = native_bytes(text)
  if platform is Windows {
    @utf16.decode_lossy(bytes)
  } else {
    @utf8.decode_lossy(bytes)
  }
}
