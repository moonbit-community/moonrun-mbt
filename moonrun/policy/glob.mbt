///|
/// Represent each UTF-8 byte by one regex character so globset's byte widths
/// and ranges are independent of the MoonBit string encoding.
fn glob_literal(c : Char) -> String {
  let out = StringBuilder()
  for b in @utf8.encode(c.to_string()) {
    out.write_string("\\u{" + b.to_int().to_string(radix=16) + "}")
  }
  out.to_string()
}

///|
fn FileRule::glob(
  base : String,
  pattern : String,
  exclude : Bool,
) -> FileRule raise {
  guard !pattern.is_empty() &&
    !pattern.contains_char('\u0000') &&
    !@path.Path(pattern).is_absolute() &&
    !pattern.split("/").any(part => part == ".." || part == ".") else {
    raise Failure("invalid relative filesystem glob")
  }
  let chars = pattern.to_array()
  let mut i = 0
  fn sequence(in_brace : Bool) -> String raise {
    let tokens : Array[String] = []
    while i < chars.length() {
      let c = chars[i]
      if in_brace && c is (',' | '}') {
        break
      }
      i += 1
      match c {
        '*' => {
          let double = chars.get(i) == Some('*')
          if double {
            i += 1
          }
          let end = chars.get(i)
          let boundary = end is (None | Some('/')) ||
            (in_brace && end is Some(',' | '}'))
          if double && tokens.is_empty() && (end is None || end == Some('/')) {
            if end == Some('/') {
              i += 1
            }
            tokens.push("(?:.*/)?")
          } else if double &&
            boundary &&
            chars.get(i - 3) == Some('/') &&
            !tokens.is_empty() {
            if end == Some('/') {
              i += 1
            }
            let previous = tokens.pop().unwrap()
            tokens.push(
              match previous {
                "(?:.*/)?" | "/.*" => previous
                _ => if end == Some('/') { "/(?:.*/)?" } else { "/.*" }
              },
            )
          } else {
            tokens.push("[^/]*")
          }
        }
        '?' => tokens.push("[^/]")
        '[' => {
          let class = StringBuilder()
          class.write_char('[')
          if chars.get(i) is Some('!' | '^') {
            class.write_char('^')
            i += 1
          }
          let mut first = true
          let mut range = false
          while i < chars.length() && (first || chars[i] != ']') {
            let item = chars[i]
            i += 1
            if !first && !range && item == '-' && chars.get(i) != Some(']') {
              class.write_char('-')
              range = true
            } else {
              class.write_string(glob_literal(item))
              range = false
            }
            first = false
          }
          guard chars.get(i) == Some(']') else {
            raise Failure("unclosed glob character class")
          }
          i += 1
          class.write_char(']')
          tokens.push(class.to_string())
        }
        '{' => {
          let branches : Array[String] = []
          for ;; {
            let branch = sequence(true)
            if !branch.is_empty() {
              branches.push(branch)
            }
            guard chars.get(i) is Some(',' | '}') else {
              raise Failure("unclosed glob alternation")
            }
            i += 1
            if chars[i - 1] == '}' {
              break
            }
          }
          if !branches.is_empty() {
            tokens.push("(?:" + branches.join("|") + ")")
          }
        }
        '}' => raise Failure("unexpected closing brace in glob")
        _ => tokens.push(glob_literal(c))
      }
    }
    if !in_brace && tokens is ["(?:.*/)?"] {
      ".*"
    } else {
      tokens.join("")
    }
  }
  let matcher = @regexp.compile("^(?:" + sequence(false) + ")$", flags="s")
  Glob(base~, pattern~, exclude~, matcher~)
}
