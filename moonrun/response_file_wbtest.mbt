///|
test "response file quoting follows the native argument-tail grammar" {
  assert_eq(
    unix_arguments(
      "'with space' '' a\\ b \"a\\q\" # comment\n@literal".iter().to_array(),
    ),
    ["with space", "", "a b", "a\\q", "@literal"],
  )
  assert_eq(
    windows_arguments(
      "\"with space\" \"\" a\\ \"a\"\"b\" @literal".iter().to_array(),
    ),
    ["with space", "", "a\\", "a\"b", "@literal"],
  )
  let malformed = try {
    ignore(unix_arguments("'unfinished".iter().to_array()))
    false
  } catch {
    _ => true
  }
  assert_true(malformed)
}
