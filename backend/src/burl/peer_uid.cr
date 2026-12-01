require "socket"

# What the kernel says about the other end of a unix socket. Linux answers
# SO_PEERCRED and macOS answers getpeereid(3); neither is in Crystal's LibC.
lib LibBurlPeer
  {% if flag?(:darwin) %}
    fun getpeereid(fd : LibC::Int, uid : LibC::UidT*, gid : LibC::GidT*) : LibC::Int
  {% else %}
    struct Ucred
      pid : LibC::Int
      uid : LibC::UidT
      gid : LibC::GidT
    end
  {% end %}
end

module Burl
  # The user at the other end of a control socket (N4). A socket whose
  # file only its owner can open already keeps other users out, but only
  # while the directory holding it stays private and only after its mode
  # is set. Asking the kernel who connected holds in both of those cases.
  module PeerUid
    # Linux's value, the same on x86_64 and aarch64.
    SO_PEERCRED = 17

    def self.own : UInt32
      LibC.getuid.to_u32
    end

    # The connecting user's id, or nil when the kernel would not say.
    def self.of(socket : UNIXSocket) : UInt32?
      {% if flag?(:darwin) %}
        uid = uninitialized LibC::UidT
        gid = uninitialized LibC::GidT
        return nil unless LibBurlPeer.getpeereid(socket.fd, pointerof(uid), pointerof(gid)) == 0
        uid.to_u32
      {% else %}
        cred = LibBurlPeer::Ucred.new
        size = LibC::SocklenT.new(sizeof(LibBurlPeer::Ucred))
        return nil unless LibC.getsockopt(socket.fd, LibC::SOL_SOCKET, SO_PEERCRED, pointerof(cred).as(Void*), pointerof(size)) == 0
        cred.uid.to_u32
      {% end %}
    end

    # True only when the kernel names `expected`: a peer it will not name
    # is refused like any other user.
    def self.allowed?(socket : UNIXSocket, expected : UInt32) : Bool
      of(socket) == expected
    end
  end
end
