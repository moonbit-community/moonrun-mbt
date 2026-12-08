// MoonBit v0 symbol grammar from moonutil/src/demangle.rs (Apache-2.0).

///|
priv struct SymbolReader {
  mut rest : BytesView
}

///|
priv suberror InvalidSymbol {
  InvalidSymbol
}

///|
fn SymbolReader::take(self : SymbolReader) -> Byte raise InvalidSymbol {
  guard self.rest is [b, .. tail] else { raise InvalidSymbol }
  self.rest = tail
  b
}

///|
fn SymbolReader::eat(self : SymbolReader, b : Byte) -> Bool {
  guard self.rest is [first, .. tail] && first == b else { return false }
  self.rest = tail
  true
}

///|
fn SymbolReader::digits(self : SymbolReader) -> String raise {
  let original = self.rest
  while self.rest is [b'0'..<=b'9', .. tail] {
    self.rest = tail
  }
  let length = original.length() - self.rest.length()
  guard length > 0 else { raise InvalidSymbol }
  @utf8.decode(original[:length])
}

///|
fn SymbolReader::identifier(self : SymbolReader) -> String raise {
  let length = @string.parse_int(self.digits())
  guard length >= 0 && length <= self.rest.length() else { raise InvalidSymbol }
  let raw = self.rest[:length]
  self.rest = self.rest[length:]
  let bytes = @buffer.Buffer()
  for i = 0; i < length; {
    if raw[i] != b'_' {
      bytes.write_byte(raw[i])
      continue i + 1
    }
    guard i + 1 < length else { raise InvalidSymbol }
    if raw[i + 1] == b'_' {
      bytes.write_byte(b'_')
      continue i + 2
    }
    guard length - i >= 3 else { raise InvalidSymbol }
    let hex = @utf8.decode(raw[i + 1:i + 3])
    guard hex.length() == 2 && hex.iter().all(c => c.is_ascii_hexdigit()) else {
      raise InvalidSymbol
    }
    bytes.write_byte(@string.parse_int(hex, radix=16).to_byte())
    continue i + 3
  }
  @utf8.decode(bytes.to_bytes())
}

///|
fn SymbolReader::package_name(self : SymbolReader) -> String raise {
  guard self.eat(b'P') else { raise InvalidSymbol }
  if self.eat(b'B') {
    return "moonbitlang/core/builtin"
  }
  let segments = if self.eat(b'C') { ["moonbitlang/core"] } else { [] }
  let count = self.take()
  guard count is (b'0'..<=b'9') else { raise InvalidSymbol }
  for _ in 0..<(count.to_int() - 48) {
    segments.push(self.identifier())
  }
  segments.join("/")
}

///|
fn qualify(pkg : String, name : String) -> String {
  if pkg.is_empty() {
    name
  } else {
    "@\{pkg}.\{name}"
  }
}

///|
fn SymbolReader::type_path(
  self : SymbolReader,
  omit_core~ : Bool = false,
) -> String raise {
  let pkg = self.package_name()
  let ident = self.identifier()
  let name = if self.eat(b'L') {
    ident + "." + self.identifier()
  } else {
    ident
  }
  if omit_core &&
    (pkg == "moonbitlang/core" || pkg.has_prefix("moonbitlang/core/")) {
    name
  } else {
    qualify(pkg, name)
  }
}

///|
fn SymbolReader::type_list(self : SymbolReader, depth : Int32) -> String raise {
  let types = []
  while !self.eat(b'E') {
    types.push(self.type_name(depth + 1))
  }
  types.join(", ")
}

///|
fn SymbolReader::type_args(self : SymbolReader, depth : Int32) -> String raise {
  let args = if self.eat(b'G') { "[" + self.type_list(depth) + "]" } else { "" }
  if self.eat(b'H') {
    args + " raise " + self.type_name(depth + 1)
  } else {
    args
  }
}

///|
fn SymbolReader::type_name(self : SymbolReader, depth : Int32) -> String raise {
  // Function names are guest metadata. Keep diagnostic parsing off the native
  // stack for pathologically deep type expressions.
  guard depth < 256 else { raise InvalidSymbol }
  match self.take() {
    b'i' => "Int"
    b'l' => "Int64"
    b'h' => "Int16"
    b'j' => "UInt"
    b'k' => "UInt16"
    b'm' => "UInt64"
    b'd' => "Double"
    b'f' => "Float"
    b'b' => "Bool"
    b'c' => "Char"
    b's' => "String"
    b'u' => "Unit"
    b'y' => "Byte"
    b'z' => "Bytes"
    b'v' => "V128"
    b'A' => "FixedArray[" + self.type_name(depth + 1) + "]"
    b'N' => "ReadOnlyArray[" + self.type_name(depth + 1) + "]"
    b'O' => "Option[" + self.type_name(depth + 1) + "]"
    b'U' => "(" + self.type_list(depth) + ")"
    b'R' => {
      let path = self.type_path()
      if self.rest is [b'G', ..] {
        path + self.type_args(depth)
      } else {
        path
      }
    }
    b'V' | b'X' | b'W' as tag => {
      let asynchronous = tag == b'V'
      let no_cancel = asynchronous && self.eat(b'N')
      let raw = tag == b'X' || (asynchronous && self.eat(b'X'))
      guard tag == b'W' || self.eat(b'W') else { raise InvalidSymbol }
      let params = self.type_list(depth)
      let result = self.type_name(depth + 1)
      let raises = if self.eat(b'Q') {
        " raise " + self.type_name(depth + 1)
      } else {
        ""
      }
      let cancel = if !no_cancel {
        ""
      } else if raises.is_empty() {
        " nocancel"
      } else {
        " + nocancel"
      }
      let prefix = if asynchronous { "async " } else { "" }
      let sig = "\{prefix}(\{params}) -> \{result}\{raises}\{cancel}"
      if raw {
        "FuncRef[" + sig + "]"
      } else {
        sig
      }
    }
    _ => raise InvalidSymbol
  }
}

///|
fn SymbolReader::suffix(self : SymbolReader) -> String raise {
  let out = StringBuilder()
  while self.eat(b'N') {
    let name = self.identifier()
    guard self.eat(b'S') else { raise InvalidSymbol }
    out.write_string(".\{name}[stamp=\{self.digits()}]")
  }
  if self.eat(b'C') {
    out.write_string(".anonymous[uuid=\{self.digits()}")
    if self.eat(b'l') {
      out.write_string(",line=\{self.digits()}")
    }
    out.write_char(']')
  }
  out.to_string()
}

///|
fn SymbolReader::symbol(self : SymbolReader) -> String raise {
  let tag = self.take()
  if tag == b'L' {
    self.eat(b'm') |> ignore
    let id = self.identifier()
    guard self.eat(b'S') else { raise InvalidSymbol }
    let stamp = self.digits()
    let name = id.strip_prefix("$").unwrap_or(id[:])
    let name = name.strip_suffix(".fn").unwrap_or(name)
    return (if name.contains("/") { "@" } else { "" }) + "\{name}/\{stamp}"
  }
  if tag == b'I' {
    let impl_type = self.type_path()
    let trait_type = self.type_path()
    let name = self.identifier()
    let nested = self.suffix()
    let args = self.type_args(0)
    return "impl \{trait_type} for \{impl_type}\{args} with \{name}\{nested}\{self.suffix()}"
  }
  let name = match tag {
    b'F' => qualify(self.package_name(), self.identifier())
    b'M' => self.type_path() + "::" + self.identifier()
    b'E' => {
      let ty = self.type_path(omit_core=true)
      let pkg = self.package_name()
      let ty = if pkg.is_empty() {
        ty
      } else {
        qualify(pkg, ty.strip_prefix("@").unwrap_or(ty[:]).to_owned())
      }
      ty + "::" + self.identifier()
    }
    _ => raise InvalidSymbol
  }
  name + self.suffix() + self.type_args(0) + self.suffix()
}

///|
fn demangle(function : String) -> String {
  let symbol = if function.split_once("._M0") is Some((_, symbol)) {
    symbol
  } else if function.strip_prefix("_M0") is Some(symbol) {
    symbol
  } else if function.strip_prefix("$_M0") is Some(symbol) {
    symbol
  } else {
    return function
  }
  let reader = { rest: @utf8.encode(symbol)[:], }
  let name = reader.symbol() catch { _ => return function }
  if reader.rest is ([] | [b'.' | b'$' | b'@', ..]) {
    name
  } else {
    function
  }
}
