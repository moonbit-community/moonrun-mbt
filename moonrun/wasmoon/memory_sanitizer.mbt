///|
fn Context::memory_sanitizer(
  self : Context,
  name : String,
  args : Array[@wasm.Value],
) -> Array[@wasm.Value] raise {
  let ptr = i32(args[if name == "register-object-alloc" { 1 } else { 0 }]).reinterpret_as_uint()
  match name {
    "register-object-alloc" => {
      if self.sanitizer_objects.get(ptr) is Some((size, stack)) {
        raise @vm.AsyncHostError(
          "moonbit:ffi/memory-sanitizer.register-object-alloc failed: object \{ptr} is already live with size \{size}" +
          (if stack.is_empty() {
            ""
          } else {
            "\nprevious allocation stack:" +
            stack +
            (if self.no_stack_trace {
              ""
            } else {
              "\ncurrent allocation stack:" + self.guest_stack(args.length())
            })
          }),
        )
      }
      self.sanitizer_objects[ptr] = (
        i32(args[0]).reinterpret_as_uint(),
        self.guest_stack(args.length(), allocation=true),
      )
      []
    }
    "register-object-free" => {
      guard self.sanitizer_objects.contains(ptr) else {
        raise @vm.AsyncHostError(
          "moonbit:ffi/memory-sanitizer.register-object-free failed: invalid object \{ptr}" +
          self.guest_stack(args.length()),
        )
      }
      self.sanitizer_objects.remove(ptr)
      []
    }
    "object-is-valid" =>
      [I32(if self.sanitizer_objects.contains(ptr) { 1 } else { 0 })]
    _ => raise @vm.UnknownImport("moonbit:ffi/memory-sanitizer", name)
  }
}

///|
fn Context::sanitizer_leak_report(self : Context) -> String {
  let total = self.sanitizer_objects
    .values()
    .fold(init=0UL, (sum, size) => sum + size.0.to_uint64())
  let count = self.sanitizer_objects.length()
  let report = StringBuilder()
  report.write_string(
    "moonrun memory sanitizer detected \{count} leaked object\{if count == 1 { "" } else { "s" }} (\{total} bytes)",
  )
  let pointers = self.sanitizer_objects.keys().to_array()
  pointers.sort()
  for ptr in pointers {
    let (size, stack) = self.sanitizer_objects[ptr]
    report.write_string("\nleaked object \{ptr} (\{size} bytes)")
    if !stack.is_empty() {
      report.write_string("\nallocation stack:" + stack)
    }
  }
  report.to_string()
}
