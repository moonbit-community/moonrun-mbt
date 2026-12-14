///|
async test "moonrun TLS handshake and large transfer" {
  let message = Bytes::make(131072, b'x')
  let bindings : Array[Bytes] = []
  @async.with_task_group(group => {
    let (server_input, client_output) = @pipe.pipe()
    let (client_input, server_output) = @pipe.pipe()
    group.spawn_bg(() => {
      defer server_input.close()
      defer server_output.close()
      let server = test_server(server_input, server_output)
      defer server.close()
      bindings.push(server.unique_channel_binding())
      @test.assert_eq(server.read_exactly(message.length()), message)
      server.write(message)
      server.shutdown()
      @test.assert_eq(server.read_all(), b"")
    })
    defer client_input.close()
    defer client_output.close()
    let client = Tls::client_from_pair(
      client_input,
      client_output,
      host="localhost",
      trust=NoVerification,
    )
    defer client.close()
    bindings.push(client.unique_channel_binding())
    assert_true(
      client.get_peer_certificate() is Some(certificate) &&
      certificate.length() > 0,
    )
    client.write(message)
    @test.assert_eq(client.read_exactly(message.length()), message)
    @test.assert_eq(client.read_all(), b"")
  }) catch {
    err => fail("TLS transfer failed with \{@debug.to_string(err)}")
  }
  @test.assert_eq(bindings.length(), 2)
  @test.assert_eq(bindings[0], bindings[1])
  assert_true(bindings[0].length() > 0)
}
