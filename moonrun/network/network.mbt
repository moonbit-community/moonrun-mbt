///|
struct HostNetwork {
  policy : @policy.Policy?
  resolved_connect : Array[@policy.ResolvedConnectRule]
  stdio : @stdio.Stdio
}

///|
pub fn HostNetwork::HostNetwork(
  policy : @policy.Policy?,
  stdio : @stdio.Stdio,
) -> HostNetwork {
  { policy, resolved_connect: [], stdio, }
}
