///|
const POLICY_TRANSFER_VERSION = 3

///|
fn transfer_field(fields : Map[String, Json], key : String) -> Json raise {
  guard fields.get(key) is Some(value) else {
    raise Failure("missing inherited policy field: \{key}")
  }
  value
}

///|
fn transfer_list(value : Json) -> Array[Json] raise {
  guard value is Array(items) else {
    raise Failure("expected an array in inherited policy")
  }
  items
}

///|
fn transfer_int(value : Json, maximum : Int32) -> Int32 raise {
  guard value is Number(number, repr=Some(digits)) &&
    digits.iter().all(c => c is ('0'..<='9')) &&
    number >= 0.0 &&
    number <= maximum.to_double() else {
    raise Failure("invalid integer in inherited policy")
  }
  number.to_int()
}

///|
fn transfer_variant(value : Json) -> (String, Json?) raise {
  let fields = policy_fields(value, ["kind", "value"])
  guard fields.get("kind") is Some(String(kind)) else {
    raise Failure("expected a rule kind in inherited policy")
  }
  (kind, fields.get("value"))
}

///|
fn transfer_tag(kind : String, value? : Json) -> Json {
  match value {
    Some(value) => { "kind": kind, "value": value }
    None => { "kind": kind }
  }
}

///|
// Rust canonicalize keeps the verbatim prefix that @sys.realpath removes.
fn windows_transfer_root(path : String) -> String {
  if path.strip_prefix("\\\\") is Some(share) {
    "\\\\?\\UNC\\" + share.to_owned()
  } else {
    "\\\\?\\" + path
  }
}

///|
fn windows_local_root(path : String) -> String {
  if path.strip_prefix("\\\\?\\UNC\\") is Some(share) {
    "\\\\" + share.to_owned()
  } else {
    path.strip_prefix("\\\\?\\").unwrap_or(path[:]).to_owned()
  }
}

///|
// Serde represents OsString as platform-specific bytes or UTF-16 code units.
fn transfer_path(path : String) -> Json {
  if @sys.platform is Windows {
    let path = windows_transfer_root(path)
    let units = [
      for i in 0..<path.length() => path[:].code_unit_at(i).to_int()
    ]
    { "Windows": units }
  } else {
    let bytes = [ for byte in @sys.native_bytes(path) => byte.to_int() ]
    { "Unix": bytes }
  }
}

///|
fn transfer_root(value : Json) -> FileRule raise {
  match transfer_variant(value) {
    ("any", None) => Any
    ("path", Some(encoded)) => Root(decode_transfer_path(encoded))
    ("glob" | "exclude_glob" as kind, Some(value)) => {
      let fields = policy_fields(value, ["base", "pattern"])
      let base = decode_transfer_path(transfer_field(fields, "base"))
      guard fields.get("pattern") is Some(String(pattern)) else {
        raise Failure("expected inherited glob pattern")
      }
      FileRule::glob(base, pattern, kind == "exclude_glob")
    }
    (kind, _) => raise Failure("unsupported inherited filesystem rule: \{kind}")
  }
}

///|
fn decode_transfer_path(encoded : Json) -> String raise {
  let windows = @sys.platform is Windows
  let platform = if windows { "Windows" } else { "Unix" }
  let units = transfer_list(
    transfer_field(policy_fields(encoded, [platform]), platform),
  ).map(value => transfer_int(value, if windows { 65535 } else { 255 }))
  let path = @sys.native_text(
    if windows {
      Bytes::makei(units.length() * 2, i => {
        (units[i / 2] >> (8 * (i % 2))).to_byte()
      })
    } else {
      Bytes::makei(units.length(), i => units[i].to_byte())
    },
  )
  guard transfer_absolute_root(path, windows) &&
    !path.contains_char('\u0000') &&
    !path.split(@path.sep.to_string()).any(part => part == "..") else {
    raise Failure("invalid inherited filesystem root")
  }
  // The sender has already resolved this root. Preserve its identity even
  // if the filesystem has changed since then.
  if windows {
    windows_local_root(path)
  } else {
    path
  }
}

///|
fn transfer_absolute_root(path : String, windows : Bool) -> Bool {
  if !windows {
    return path.has_prefix("/")
  }
  if path.contains_char('/') {
    return false
  }
  let path = path[:]
  let drive_path = path.strip_prefix("\\\\?\\").unwrap_or(path)
  if drive_path is ['a'..<='z' | 'A'..<='Z', ':', '\\', ..] {
    return true
  }
  let share = if path.has_prefix("\\\\?\\") {
    path.strip_prefix("\\\\?\\UNC\\")
  } else {
    path.strip_prefix("\\\\")
  }
  share is Some(share) &&
  share.split("\\").take(2).collect() is [server, directory] &&
  !server.is_empty() &&
  !directory.is_empty() &&
  server != "."
}

///|
fn DnsRule::from_transfer(value : Json) -> DnsRule raise {
  match transfer_variant(value) {
    ("any", None) => Any
    ("exact", Some(String(name))) if name != "*" && !name.has_prefix("*.") =>
      Exact(transfer_dns_name(name))
    ("subdomain", Some(String(suffix))) => Subdomain(transfer_dns_name(suffix))
    _ => raise Failure("invalid inherited DNS rule")
  }
}

///|
fn transfer_dns_name(name : String) -> String raise {
  guard !name.is_empty() &&
    dns_name(name) == name &&
    !name.contains_char('\u0000') else {
    raise Failure("invalid inherited DNS name")
  }
  name
}

///|
fn DnsRule::to_transfer(self : DnsRule) -> Json {
  match self {
    Any => transfer_tag("any")
    Exact(name) => transfer_tag("exact", value=Json::string(name))
    Subdomain(suffix) => transfer_tag("subdomain", value=Json::string(suffix))
  }
}

///|
fn SocketRule::from_transfer(value : Json) -> SocketRule raise {
  let fields = policy_fields(value, ["host", "port"])
  let host : SocketHostRule = match
    transfer_variant(transfer_field(fields, "host")) {
    ("any", None) => Any
    ("ip", Some(String(ip))) if !ip.contains_char('%') =>
      Ip(
        @sys.Addr::parse(
          if ip.contains_char(':') {
            "[\{ip}]:0"
          } else {
            "\{ip}:0"
          },
        ),
      )
    ("name", Some(pattern)) => Name(DnsRule::from_transfer(pattern))
    _ => raise Failure("invalid inherited socket host")
  }
  let port = match transfer_variant(transfer_field(fields, "port")) {
    ("any", None) => None
    ("exact", Some(port)) => Some(transfer_int(port, 65535))
    _ => raise Failure("invalid inherited socket port")
  }
  { host, port, }
}

///|
fn SocketRule::to_transfer(self : SocketRule) -> Json raise {
  let host = match self.host {
    Any => transfer_tag("any")
    Name(pattern) => transfer_tag("name", value=pattern.to_transfer())
    Ip(address) => {
      let text = address.to_string()
      let ip = if address.is_ipv6() {
        guard !text.contains_char('%') else {
          raise Failure("cannot transfer a scoped IPv6 policy address")
        }
        text[1:text.rev_find("]").unwrap()].to_owned()
      } else {
        text[:text.rev_find(":").unwrap()].to_owned()
      }
      transfer_tag("ip", value=Json::string(ip))
    }
  }
  let port = match self.port {
    None => transfer_tag("any")
    Some(port) => transfer_tag("exact", value=Json(port))
  }
  { "host": host, "port": port }
}

///|
fn RuleGroup::from_transfer(value : Json) -> RuleGroup raise {
  let fields = policy_fields(value, ["fs", "net", "process"])
  let fs = policy_fields(transfer_field(fields, "fs"), ["read", "write"])
  let net = policy_fields(transfer_field(fields, "net"), [
    "dns", "connect", "bind",
  ])
  let read = transfer_list(transfer_field(fs, "read")).map(transfer_root)
  let write = transfer_list(transfer_field(fs, "write")).map(transfer_root)
  let dns = transfer_list(transfer_field(net, "dns")).map(
    DnsRule::from_transfer,
  )
  let connect = transfer_list(transfer_field(net, "connect")).map(
    SocketRule::from_transfer,
  )
  let bind = transfer_list(transfer_field(net, "bind")).map(
    SocketRule::from_transfer,
  )
  guard bind.all(rule => !(rule.host is Name(_))) else {
    raise Failure("bind policy rules must use an IP address or *")
  }
  let (spawn, programs) = match
    transfer_variant(transfer_field(fields, "process")) {
    ("allow_all", None) => (true, [])
    ("scoped", Some(Array(commands))) =>
      (
        false,
        commands.map(command => {
          let fields = policy_fields(command, ["program", "args_prefix"])
          ignore(transfer_field(fields, "args_prefix"))
          ProcessRule::from_fields(fields)
        }),
      )
    _ => raise Failure("invalid inherited process rules")
  }
  { read, write, dns, connect, bind, spawn, programs, }
}

///|
fn RuleGroup::to_transfer(self : RuleGroup) -> Json raise {
  let root = fn(rule : FileRule) -> Json {
    match rule {
      Any => transfer_tag("any")
      Root(path) => transfer_tag("path", value=transfer_path(path))
      Glob(base~, pattern~, exclude~, ..) =>
        transfer_tag(if exclude { "exclude_glob" } else { "glob" }, value={
          "base": transfer_path(base),
          "pattern": pattern,
        })
    }
  }
  let process = if self.spawn {
    transfer_tag("allow_all")
  } else {
    transfer_tag(
      "scoped",
      value=Json::array(
        self.programs.map(rule => {
          "program": rule.program,
          "args_prefix": rule.args,
        }),
      ),
    )
  }
  {
    "fs": { "read": self.read.map(root), "write": self.write.map(root) },
    "net": {
      "dns": self.dns.map(DnsRule::to_transfer),
      "connect": self.connect.map(SocketRule::to_transfer),
      "bind": self.bind.map(SocketRule::to_transfer),
    },
    "process": process,
  }
}

///|
fn Policy::from_inherited_json(contents : String) -> Policy raise {
  let value = @json.parse(
    contents,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  )
  if value is Object(fields) &&
    (fields.contains("version") || fields.contains("rule_groups")) {
    let fields = policy_fields(value, ["version", "rule_groups"])
    guard transfer_field(fields, "version") is Number(_, repr=Some(version)) &&
      version == POLICY_TRANSFER_VERSION.to_string() else {
      raise Failure("unsupported inherited policy transfer version")
    }
    let groups = transfer_list(transfer_field(fields, "rule_groups")).map(
      RuleGroup::from_transfer,
    )
    guard !groups.is_empty() else {
      raise Failure("inherited policy must contain a rule group")
    }
    { groups, from_host: ["*"], required_from_host: [], set: {}, }
  } else {
    // Older MoonBit parents sent the user policy shape over the handle.
    Policy::from_value(value, @env.current_dir().unwrap_or("."))
  }
}

///|
/// Encode effective restrictions without serializing environment provisioning.
pub fn Policy::inherited_json(self : Policy) -> String raise {
  let value : Json = {
    "version": POLICY_TRANSFER_VERSION,
    "rule_groups": self.groups.map(RuleGroup::to_transfer),
  }
  value.stringify()
}
