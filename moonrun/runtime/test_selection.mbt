///|
fn parse_test_selection(
  selection : String,
) -> Array[(String, Array[(UInt32, UInt32)])] raise {
  if selection.is_empty() {
    return []
  }
  if !selection.trim_start().has_prefix("{") {
    let selected = []
    for entry in selection.split("/") {
      guard entry.rev_split_once(":") is Some((file, ranges)) else {
        raise @vm.LinkErrorDetail("missing MoonBit test ranges")
      }
      let indices = []
      for range in ranges.split(",") {
        guard range.split_once("-") is Some((start, end)) else {
          raise @vm.LinkErrorDetail("invalid MoonBit test index range")
        }
        indices.push((@string.parse_uint(start), @string.parse_uint(end)))
      }
      selected.push((file.to_owned(), indices))
    }
    return selected
  }
  let json = @json.parse(selection)
  guard json is { "package": String(_), "file_and_index": Array(files), .. } else {
    raise @vm.LinkErrorDetail(
      "invalid MoonBit test arguments: expected package and file_and_index",
    )
  }
  let selected = []
  for file in files {
    guard file is [String(name), Array(ranges)] else {
      raise @vm.LinkErrorDetail("invalid MoonBit test file selection")
    }
    let indices = []
    for range in ranges {
      guard range is { "start": Number(start, ..), "end": Number(end, ..), .. } &&
        start >= 0 &&
        end >= 0 &&
        start <= 4294967295 &&
        end <= 4294967295 &&
        start == start.to_uint().to_double() &&
        end == end.to_uint().to_double() else {
        raise @vm.LinkErrorDetail("invalid MoonBit test index range")
      }
      indices.push((start.to_uint(), end.to_uint()))
    }
    selected.push((name, indices))
  }
  selected
}
