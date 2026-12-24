///|
pub struct Stdio {
  stdin : (() -> Bytes)?
  stdout : ((Bytes) -> Unit)?
  stderr : ((Bytes) -> Unit)?
  priv mut input : Bytes
  priv mut input_offset : Int32
  priv mut high_surrogate : Int32?
  priv stdout_buffer : FixedArray[Byte]
  priv mut stdout_length : Int32
  priv scratch : FixedArray[Byte]
}

///|
pub fn Stdio::Stdio(
  stdin : (() -> Bytes)?,
  stdout : ((Bytes) -> Unit)?,
  stderr : ((Bytes) -> Unit)?,
) -> Stdio {
  {
    stdin,
    stdout,
    stderr,
    input: b"",
    input_offset: 0,
    high_surrogate: None,
    stdout_buffer: FixedArray::make(4096, b'\x00'),
    stdout_length: 0,
    scratch: FixedArray::make(4, b'\x00'),
  }
}
