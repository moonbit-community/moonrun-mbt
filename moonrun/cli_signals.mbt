///|
extern "C" fn open_signal_relay() -> Bool = "moonrun_cli_signal_open"

///|
extern "C" fn set_signal_interests(mask : Int32) -> Unit = "moonrun_cli_signal_set"

///|
extern "C" fn take_signals() -> Int32 = "moonrun_cli_signal_take"

///|
extern "C" fn close_signal_relay() -> Unit = "moonrun_cli_signal_close"

///|
extern "C" fn terminate_by_signal(signal : Int32) -> Unit = "moonrun_native_terminate_process_by_signal"

///|
fn run_cli(
  program : @runtime.Module,
  args : Array[String],
  test_args : String?,
  policy : @runtime.Policy?,
  stack_size : Int64,
  no_stack_trace : Bool,
) -> @runtime.RunOutcome raise {
  guard open_signal_relay() else {
    raise Failure("failed to initialize signal relay")
  }
  defer close_signal_relay()
  let signals = [@sys.Signal::SIGINT, SIGTERM, SIGHUP, SIGBREAK].map(s => {
    s.to_int()
  })
  let mut interests = 0
  let mut pending = 0
  let control = @runtime.RunControl(
    on_subscriptions=subscriptions => {
      let mut mask = 0
      for index, signal in signals {
        if signal >= 0 && subscriptions.contains(signal) {
          mask = mask | (1 << index)
        }
      }
      if interests != mask {
        interests = mask
        pending = pending & mask
        set_signal_interests(mask)
      }
    },
    poll=() => {
      guard interests != 0 else { return None }
      pending = pending | (take_signals() & interests)
      for index, signal in signals {
        let bit = 1 << index
        if (pending & bit) != 0 {
          pending = pending & bit.lnot()
          return Some(signal)
        }
      }
      None
    },
  )
  program.run(
    args~,
    test_args?,
    control~,
    policy?,
    stack_size~,
    no_stack_trace~,
  )
}
