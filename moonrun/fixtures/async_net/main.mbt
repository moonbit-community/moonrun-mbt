///|
async fn main {
  let local_address = @socket.Addr::resolve(
    "localhost",
    port=80,
    protocol=OnlyV4,
  )
  assert_true(local_address.ip is Ipv4(_))
  assert_eq(local_address.port, 80)
  @async.with_task_group(group => {
    let server = @socket.TcpServer(
      @socket.Addr(@socket.IpAddr::v4(0x7F000001U), 0),
    )
    defer server.close()
    let echo = group.spawn(() => {
      let connection = server.accept()
      defer connection.close()
      let bytes = connection.read_exactly(6)
      assert_eq(bytes, b"hello\x00")
      connection.write(bytes)
    })
    let client = @socket.Tcp::connect(server.local_addr())
    defer client.close()
    client.write(b"hello\x00")
    assert_eq(client.read_exactly(6), b"hello\x00")
    echo.wait()
  })
  let server = @socket.UdpServer(
    @socket.Addr(@socket.IpAddr::v4(0x7F000001U), 0),
  )
  defer server.close()
  let client = @socket.UdpClient(server.local_addr())
  defer client.close()
  client.send(b"datagram\x00")
  let bytes = FixedArray::make(32, b'\x00')
  let (count, peer) = server.recv_into(bytes.mut_view())
  assert_eq(count, 9)
  assert_eq(Bytes::from_array(bytes[:count]), b"datagram\x00")
  server.send(b"reply", peer)
  assert_eq(client.recv_into(bytes.mut_view()), 5)
  assert_eq(Bytes::from_array(bytes[:5]), b"reply")
  @stdio.stdout.write(b"async TCP and UDP passed\n")
}
