///|
async fn main {
  let server = @socket.TcpServer(
    @socket.Addr(@socket.IpAddr::v4(0x7F000001U), 0),
  )
  defer server.close()
  @stdio.stdout.text.write("\{server.local_addr()}\n")
  let connection = server.accept()
  connection.close()
  raise Failure("unexpected connection")
}
