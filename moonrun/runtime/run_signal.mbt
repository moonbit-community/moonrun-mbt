///|
/// Per-run signal delivery. Embedding applications retain ownership of OS
/// signal handlers and can forward a signal to the active guest explicitly.
pub struct RunControl {
  priv on_subscriptions : ((Set[Int32]) -> Unit)?
  priv poll : (() -> Int32?)?
  priv mut deliver : ((Int32) -> Bool raise)?
}

///|
/// Poll during host calls and event-bus waits. Pure Wasm loops run uninterrupted.
/// `on_subscriptions` reports signals the guest can receive and clears them on exit.
/// A returned signal is delivered to the guest, or terminates it if unhandled.
pub fn RunControl::RunControl(
  poll? : () -> Int32?,
  on_subscriptions? : (Set[Int32]) -> Unit,
) -> RunControl {
  { deliver: None, poll, on_subscriptions, }
}

///|
/// Return false if no guest is running or the guest has not subscribed.
pub fn RunControl::send_signal(self : RunControl, signal : Int32) -> Bool raise {
  match self.deliver {
    Some(deliver) => deliver(signal)
    None => false
  }
}
