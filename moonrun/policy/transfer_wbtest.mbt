///|
test "v3 transfer preserves intersected restrictions and group-scoped DNS grants" {
  let snapshot =
    #|{"version":3,"rule_groups":[
    #|  {"fs":{"read":[{"kind":"any"}],"write":[{"kind":"any"}]},
    #|   "net":{"dns":[],"bind":[],"connect":[
    #|     {"host":{"kind":"name","value":{"kind":"exact","value":"api.example.com"}},
    #|      "port":{"kind":"exact","value":443}}]},
    #|   "process":{"kind":"allow_all"}},
    #|  {"fs":{"read":[{"kind":"any"}],"write":[]},
    #|   "net":{"dns":[{"kind":"exact","value":"api.example.com"}],"bind":[],"connect":[
    #|     {"host":{"kind":"ip","value":"192.0.2.9"},"port":{"kind":"any"}}]},
    #|   "process":{"kind":"scoped","value":[{"program":"tool","args_prefix":["safe"]}]}}
    #|]}
  let policy = Policy::from_inherited_json(snapshot)
  let round_trip = Policy::from_inherited_json(policy.inherited_json())
  for policy in [policy, round_trip] {
    assert_true(policy.allows_path("file", read=true, write=false))
    assert_false(policy.allows_path("file", read=false, write=true))
    assert_true(policy.allows_lookup("api.example.com"))
    assert_false(policy.allows_lookup("other.example.com"))
    let allowed = @sys.Addr::parse("192.0.2.9:0")
    let blocked = @sys.Addr::parse("192.0.2.10:0")
    assert_false(policy.allows_socket(false, allowed, 443))
    for ip in [allowed, blocked] {
      let resolved = policy.resolved_connect_rules("api.example.com", ip)
      assert_eq(
        policy.allows_socket(false, ip, 443, resolved=resolved[:]),
        ip == allowed,
      )
      assert_false(policy.allows_socket(false, ip, 80, resolved=resolved[:]))
    }
    let (allowed_command, denied_command) = if @sys.platform is Windows {
      ("tool.exe safe", "tool.exe unsafe")
    } else {
      ("tool", "tool")
    }
    assert_true(policy.allows_process(allowed_command, ["tool", "safe"]))
    assert_false(policy.allows_process(denied_command, ["tool", "unsafe"]))
  }
}

///|
test "v3 transfer rejects rules it cannot enforce" {
  let group =
    #|{"fs":{"read":[{"kind":"any"}],"write":[]},"net":{"dns":[],"bind":[],"connect":[]},"process":{"kind":"allow_all"}}
  let exclusion = group.replace(
    old="{\"kind\":\"any\"}",
    new="{\"kind\":\"exclude_glob\",\"value\":{\"base\":{\"Unix\":[47]},\"pattern\":\"secret\"}}",
  )
  for
    source in [
      "{\"version\":4,\"rule_groups\":[\{group}]}",
      "{\"version\":3.0,\"rule_groups\":[\{group}]}",
      "{\"version\":3,\"rule_groups\":[]}",
      "{\"version\":3,\"rule_groups\":[\{exclusion}]}",
    ] {
    let decoded = Some(Policy::from_inherited_json(source)) catch { _ => None }
    assert_true(decoded is None)
  }
}

///|
test "legacy inheritance remains readable and v3 excludes environment provisioning" {
  let source =
    #|{"fs":{"read":["*"],"write":[]},"env":{"from_host":["*"],"set":{"TOKEN":"private value"}}}
  let legacy = Policy::from_inherited_json(source)
  assert_eq(legacy.environment({}).get("TOKEN"), Some("private value"))
  let snapshot = legacy.inherited_json()
  assert_false(snapshot.contains("private value"))
  let decoded = Policy::from_inherited_json(snapshot)
  assert_true(decoded.allows_path("file", read=true, write=false))
  assert_false(decoded.allows_path("file", read=false, write=true))
  assert_eq(
    decoded.environment({ "TOKEN": "provided" }).get("TOKEN"),
    Some("provided"),
  )
}
