///|
/// Only the first argument is a response-file reference. Tokens read from it
/// and the original command-line suffix are passed through without expansion.
fn expand_response_file(args : Array[String]) -> Array[String] raise {
  guard args.get(0) is Some(first) &&
    first.has_prefix("@") &&
    first.length() > 1 else {
    return args
  }
  let path = first[1:].to_owned()
  let text = @sys.read_file_to_string(path) catch {
    err => raise Failure("failed to read moonrun response file \{path}: \{err}")
  }
  let chars = text.strip_prefix("\u{feff}").unwrap_or(text[:]).iter().to_array()
  let expanded = if @sys.platform is Windows {
    windows_arguments(chars)
  } else {
    unix_arguments(chars) catch {
      _ => raise Failure("invalid quoting in moonrun response file \{path}")
    }
  }
  [..expanded, ..args[1:]]
}

///|
fn unix_arguments(chars : Array[Char]) -> Array[String] raise {
  let args = []
  let word = StringBuilder()
  let mut started = false
  let mut quote : Char? = None
  for i = 0; i < chars.length(); {
    let c = chars[i]
    if quote is None && c is (' ' | '\t' | '\n') {
      if started {
        args.push(word.to_string())
        word.reset()
        started = false
      }
    } else if !started && c == '#' {
      let mut j = i + 1
      while j < chars.length() && chars[j] != '\n' {
        j += 1
      }
      continue j
    } else {
      started = true
      if quote == Some(c) {
        quote = None
      } else if quote is None && c is ('\'' | '"') {
        quote = Some(c)
      } else if quote != Some('\'') && c == '\\' {
        guard chars.get(i + 1) is Some(next) else {
          raise Failure("trailing escape")
        }
        if quote == Some('"') && !(next is ('$' | '`' | '"' | '\\' | '\n')) {
          word.write_char('\\')
        }
        if next != '\n' {
          word.write_char(next)
        }
        continue i + 2
      } else {
        word.write_char(c)
      }
    }
    continue i + 1
  }
  guard quote is None else { raise Failure("unclosed quote") }
  if started {
    args.push(word.to_string())
  }
  args
}

///|
fn windows_arguments(chars : Array[Char]) -> Array[String] {
  let args = []
  for i = 0; i < chars.length(); {
    if chars[i].is_whitespace() {
      continue i + 1
    }
    let word = StringBuilder()
    let mut quoted = false
    let mut j = i
    while j < chars.length() && (quoted || !chars[j].is_whitespace()) {
      let start = j
      while j < chars.length() && chars[j] == '\\' {
        j += 1
      }
      let count = j - start
      if chars.get(j) == Some('"') {
        for _ in 0..<(count / 2) {
          word.write_char('\\')
        }
        j += 1
        if count % 2 != 0 {
          word.write_char('"')
        } else if quoted && chars.get(j) == Some('"') {
          word.write_char('"')
          j += 1
        } else {
          quoted = !quoted
        }
      } else {
        for _ in 0..<count {
          word.write_char('\\')
        }
        if j == chars.length() || (!quoted && chars[j].is_whitespace()) {
          break
        }
        word.write_char(chars[j])
        j += 1
      }
    }
    args.push(word.to_string())
    continue j
  }
  args
}
