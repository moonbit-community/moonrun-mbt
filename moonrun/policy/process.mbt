///|
priv struct ProcessRule {
  program : String
  args : Array[String]
  windows_prefix : String
}

///|
fn ProcessRule::from_fields(fields : Map[String, Json]) -> ProcessRule raise {
  guard fields.get("program") is Some(String(program)) &&
    !program.is_empty() &&
    !program.contains_char('\u0000') else {
    raise Failure("process program must not be empty or contain NUL")
  }
  let args = policy_strings(fields.get("args_prefix"))
  guard args.all(arg => !arg.contains_char('\u0000')) else {
    raise Failure("args_prefix must not contain NUL")
  }
  let lower = ascii_lower(program)
  let command = if lower.has_suffix(".exe") || lower.has_suffix(".com") {
    program
  } else {
    program + ".exe"
  }
  let windows_prefix = [
    quote_windows_arg(command),
    ..args.map(quote_windows_arg),
  ].join(" ")
  { program, args, windows_prefix, }
}

///|
fn quote_windows_arg(text : String) -> String {
  if text.is_empty() {
    return "\"\""
  }
  if !text.iter().any(c => c is (' ' | '\t' | '"' | '\u0000')) {
    return text
  }
  let output = StringBuilder()
  output.write_char('"')
  let mut slashes = 0
  for c in text {
    if c == '\\' {
      slashes += 1
      continue
    }
    output.write_string(
      String::make(
        slashes * (if c == '"' { 2 } else { 1 }) +
        (if c == '"' { 1 } else { 0 }),
        '\\',
      ),
    )
    slashes = 0
    output.write_char(c)
  }
  output.write_string(String::make(slashes * 2, '\\'))
  output.write_char('"')
  output.to_string()
}

///|
pub fn Policy::allows_process(
  self : Policy,
  command : String,
  args : Array[String],
) -> Bool {
  self.groups.all(group => {
    group.spawn ||
    group.programs.any(rule => {
      if @sys.platform is Windows {
        command == rule.windows_prefix ||
        command.has_prefix(rule.windows_prefix + " ")
      } else {
        command == rule.program &&
        args.get(0) == Some(command) &&
        args.length() > rule.args.length() &&
        rule.args
        .iter()
        .mapi((index, expected) => args[index + 1] == expected)
        .all(value => value)
      }
    })
  })
}
