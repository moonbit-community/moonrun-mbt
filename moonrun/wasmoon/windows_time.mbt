///|
extern "C" fn timezone_size() -> Int32 = "moonrun_timezone_size"

///|
#borrow(capture)
extern "C" fn timezone_capture(capture : FixedArray[Byte]) -> Int32 = "moonrun_timezone_capture"

///|
#borrow(capture, output)
extern "C" fn timezone_query(
  capture : FixedArray[Byte],
  query : Int32,
  year : Int32,
  output : FixedArray[Byte],
  capacity : Int32,
) -> Int32 = "moonrun_timezone_query"

///|
fn Context::windows_time(
  self : Context,
  caller : @vm.Caller,
  name : String,
  args : Array[@wasm.Value],
) -> Array[@wasm.Value] raise {
  let captures = self.runtime.time_zones
  if name == "time/windows/free_time_zone" {
    guard @sys.platform is Windows else { return [I32(@sys.errno_ENOTSUP)] }
    let handle = i64(args[0])
    guard captures.contains(handle) else { return [I32(@sys.bad_fd_errno)] }
    captures.remove(handle)
    return [I32(0)]
  }
  let memory = guest_memory(caller) catch {
    _ => return [I32(@sys.fault_errno)]
  }
  guard @sys.platform is Windows else { return [I32(@sys.errno_ENOTSUP)] }
  let (pointer, size) = match name {
    "time/windows/get_dynamic_time_zone_information" => (i32(args[0]), 8)
    "time/windows/get_time_zone_metadata" => (i32(args[1]), i32(args[2]))
    "time/windows/get_dynamic_time_zone_information_effective_years" =>
      (i32(args[1]), 8)
    "time/windows/get_current_time_zone_rule" => (i32(args[1]), 44)
    _ => (i32(args[2]), 44)
  }
  let offset = pointer.reinterpret_as_uint().to_int64()
  guard offset + size.reinterpret_as_uint().to_int64() <= memory.byte_len() else {
    return [I32(@sys.fault_errno)]
  }
  if name == "time/windows/get_dynamic_time_zone_information" {
    let capture = FixedArray::make(timezone_size(), b'\x00')
    let err = timezone_capture(capture)
    guard err == 0 else { return [I32(err)] }
    let handle = self.runtime.handles.allocate()
    captures[handle] = capture
    memory.store_i64_at(offset, handle)
  } else {
    let query = match name {
      "time/windows/get_time_zone_metadata" => 0
      "time/windows/get_dynamic_time_zone_information_effective_years" => 1
      "time/windows/get_current_time_zone_rule" => 2
      _ => 3
    }
    let year = if query == 3 { i32(args[1]) } else { 0 }
    guard year.reinterpret_as_uint() <= 65535U else { return [I32(87)] }
    guard captures.get(i64(args[0])) is Some(capture) else {
      return [I32(@sys.bad_fd_errno)]
    }
    let capacity = UInt32::min(size.reinterpret_as_uint(), 264U).reinterpret_as_int()
    let output = FixedArray::make(capacity, b'\x00')
    let err = timezone_query(capture, query, year, output, capacity)
    guard err == 0 else { return [I32(err)] }
    let count = if query == 0 {
      8 + output[4].to_int() + (output[5].to_int() << 8)
    } else {
      size
    }
    memory.init_data_at(offset, Bytes::from_array(output[:count]))
  }
  [I32(0)]
}
