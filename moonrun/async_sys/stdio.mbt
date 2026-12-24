///|
pub struct StandardStream {
  descriptor : Int32
}

///|
pub let stdin : StandardStream = { descriptor: 0, }

///|
pub let stdout : StandardStream = { descriptor: 1, }

///|
pub let stderr : StandardStream = { descriptor: 2, }

///|
pub trait BytesLike {
  fn bytes(Self) -> Bytes
}

///|
pub impl BytesLike for Bytes with fn bytes(self) {
  self
}

///|
pub impl BytesLike for String with fn bytes(self) {
  @utf8.encode(self)
}

///|
#borrow(data, code)
extern "C" fn write_stream_bytes(
  fd : Fd,
  data : Bytes,
  offset : Int32,
  length : Int32,
  code : Ref[Int32],
) -> Int32 = "moonrun_write_stream_sync"

///|
#borrow(data, code)
extern "C" fn write_stream_fixed(
  fd : Fd,
  data : FixedArray[Byte],
  offset : Int32,
  length : Int32,
  code : Ref[Int32],
) -> Int32 = "moonrun_write_stream_sync"

///|
pub fn[T : BytesLike] StandardStream::write(
  self : StandardStream,
  value : T,
) -> Unit raise {
  let data = value.bytes()
  if data.is_empty() {
    return
  }
  let code = Ref(0)
  if write_stream_bytes(
      standard_fd(self.descriptor),
      data,
      0,
      data.length(),
      code,
    ) <
    0 {
    raise OSError(code.val, context="standard output")
  }
}

///|
pub fn StandardStream::write_fixed(
  self : StandardStream,
  data : FixedArray[Byte],
  length : Int32,
) -> Unit raise {
  if length <= 0 {
    return
  }
  let code = Ref(0)
  if write_stream_fixed(standard_fd(self.descriptor), data, 0, length, code) < 0 {
    raise OSError(code.val, context="standard output")
  }
}

///|
pub fn StandardStream::read_some(
  self : StandardStream,
  max_len~ : Int32,
) -> Bytes? raise {
  let data = checked(
    read_job(standard_fd(self.descriptor), max_len, -1L),
    "standard input",
  )
  if data.is_empty() {
    None
  } else {
    Some(data)
  }
}

///|
pub fn StandardStream::read_all(self : StandardStream) -> Bytes raise {
  let output = @buffer.Buffer()
  for ;; {
    match self.read_some(max_len=65536) {
      Some(bytes) => output.write_bytesview(bytes)
      None => break
    }
  }
  output.to_bytes()
}

///|
pub fn StandardStream::fd(self : StandardStream) -> Fd {
  standard_fd(self.descriptor)
}
