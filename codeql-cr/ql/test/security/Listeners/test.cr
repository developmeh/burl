# Controls for security/Listeners.ql. Every call marked "row" must be a
# row of Listeners.expected, and no other call may be.

def listen_everywhere(host, port, socket_path, server)
  TCPServer.new(host, port)                     # row
  TCPServer.new("127.0.0.1", 0)                 # row
  UNIXServer.new(socket_path)                   # row
  UDPSocket.new.bind("0.0.0.0", 5353)           # row
  server.bind_tcp(host, port, reuse_port: true) # row
  server.bind_unix(socket_path)                 # row
end

def not_listening(host, port, client)
  # Connecting is not listening.
  TCPSocket.new(host, port)
  UNIXSocket.new("/run/x.sock")
  # A bind with nothing given, and a `new` on another type.
  client.bind
  Server.new(host, port)
end
