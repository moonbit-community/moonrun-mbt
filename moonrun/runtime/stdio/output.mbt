///|
pub fn Stdio::flush_stdout(self : Stdio) -> Unit raise {
  let length = self.stdout_length
  if length <= 0 {
    return
  }
  self.stdout_length = 0
  if self.stdout is Some(write) {
    write(Bytes::from_array(self.stdout_buffer[:length]))
  } else {
    @sys.stdout.write_fixed(self.stdout_buffer, length)
  }
}

///|
fn encode_utf8_scalar(
  target : FixedArray[Byte],
  offset : Int32,
  codepoint : Int32,
) -> Int32 {
  if codepoint <= 0x7F {
    target[offset] = codepoint.to_byte()
    1
  } else if codepoint <= 0x7FF {
    target[offset] = (0xC0 | (codepoint >> 6)).to_byte()
    target[offset + 1] = (0x80 | (codepoint & 0x3F)).to_byte()
    2
  } else if codepoint <= 0xFFFF {
    target[offset] = (0xE0 | (codepoint >> 12)).to_byte()
    target[offset + 1] = (0x80 | ((codepoint >> 6) & 0x3F)).to_byte()
    target[offset + 2] = (0x80 | (codepoint & 0x3F)).to_byte()
    3
  } else {
    target[offset] = (0xF0 | (codepoint >> 18)).to_byte()
    target[offset + 1] = (0x80 | ((codepoint >> 12) & 0x3F)).to_byte()
    target[offset + 2] = (0x80 | ((codepoint >> 6) & 0x3F)).to_byte()
    target[offset + 3] = (0x80 | (codepoint & 0x3F)).to_byte()
    4
  }
}

///|
pub fn Stdio::write_char(
  self : Stdio,
  fd : Int32,
  codepoint : Int32,
) -> Unit raise {
  guard codepoint >= 0 &&
    codepoint <= 0x10FFFF &&
    !(codepoint >= 0xD800 && codepoint <= 0xDFFF) else {
    raise @sys.Invalid
  }
  if fd == 1 && self.stdout is None {
    if self.stdout_length + 4 > self.stdout_buffer.length() {
      self.flush_stdout()
    }
    let width = encode_utf8_scalar(
      self.stdout_buffer,
      self.stdout_length,
      codepoint,
    )
    self.stdout_length += width
    if codepoint == 0x0A {
      self.flush_stdout()
    }
    return
  }
  if fd == 2 {
    self.flush_stdout()
  }
  let width = encode_utf8_scalar(self.scratch, 0, codepoint)
  let callback = if fd == 2 { self.stderr } else { self.stdout }
  if callback is Some(write) {
    write(Bytes::from_array(self.scratch[:width]))
  } else if fd == 2 {
    @sys.stderr.write_fixed(self.scratch, width)
  } else {
    @sys.stdout.write_fixed(self.scratch, width)
  }
}

///|
pub fn Stdio::output(self : Stdio, fd : Int32, bytes : Bytes) -> Unit raise {
  self.flush_stdout()
  let callback = if fd == 2 { self.stderr } else { self.stdout }
  if callback is Some(write) {
    write(bytes)
  } else if fd == 2 {
    @sys.stderr.write(bytes)
  } else {
    @sys.stdout.write(bytes)
  }
}

///|
pub fn Stdio::print_unit(self : Stdio, unit : Int32) -> Unit raise {
  // Preserve the Rust runner UTF-16 writer, including a pending high surrogate
  // across intervening scalar output.
  if unit >= 0xD800 && unit <= 0xDBFF {
    if self.high_surrogate is Some(_) {
      self.write_char(1, 0xFFFD)
    }
    self.high_surrogate = Some(unit)
    return
  }
  let codepoint = if unit >= 0xDC00 && unit <= 0xDFFF {
    let high = self.high_surrogate
    self.high_surrogate = None
    match high {
      Some(high) => 0x10000 + ((high - 0xD800) << 10) + unit - 0xDC00
      None => 0xFFFD
    }
  } else {
    unit
  }
  self.write_char(1, codepoint)
}
