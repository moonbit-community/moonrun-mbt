// Compatibility cases from moonutil/src/demangle.rs (Apache-2.0).

///|
test "diagnostics demangle MoonBit functions and preserve unknown frame names" {
  for
    (symbol, expected) in [
      ("_M0FP13pkg3foo", "@pkg.foo"),
      ("_M0MP13pkg4Type3bar", "@pkg.Type::bar"),
      (
        "_M0IP13pkg4ImplP13pkg5Trait3run", "impl @pkg.Trait for @pkg.Impl with run",
      ),
      ("_M0EP13pkg4TypeP14util3new", "@util.pkg.Type::new"),
      ("_M0Lm7$foo.fnS12", "foo/12"),
      (
        "module._M0FP017____moonbit__mainN11wasi__entryS1", "__moonbit_main.wasi_entry[stamp=1]",
      ),
      ("module._M0not_a_symbol", "module._M0not_a_symbol"),
      ("_M0FP15myapp5applyGWiEsE", "@myapp.apply[(Int) -> String]"),
    ] {
    assert_eq(demangle(symbol), expected, msg=symbol)
  }
}
