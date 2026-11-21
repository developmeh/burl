require "../paths"
require "./settings"

module Burl
  module Router
    # Where the router service's control socket is, for the service that
    # listens on it and for every program that talks to it.
    #
    # A unix socket's path must fit `sockaddr_un.sun_path`: 108 bytes on
    # Linux and 104 on macOS, the last of them for the terminating NUL.
    # `$XDG_RUNTIME_DIR` is short on Linux; macOS has no such variable, so
    # the socket lives in `Paths.config_dir` there, which is
    # `~/Library/Application Support/burl` and fits for any ordinary user
    # name. A path over the limit is refused with the number, never cut
    # short, because a cut path names some other file.
    #
    # macOS is unverified: nothing here has run on a Mac (the policy in
    # `Burl::Paths`).
    module SocketPath
      ENV_VAR = "BURL_ROUTER_SOCKET"
      FILE    = "burl-router.sock"

      LIMIT = {% if flag?(:darwin) %} 104 {% else %} 108 {% end %}

      # The override, else `$XDG_RUNTIME_DIR`, else the config directory.
      # The environment is read first on every platform, so a spec that
      # sets it never reaches a person's real socket.
      def self.default : String
        if override = ENV[ENV_VAR]?.presence
          return override
        end
        File.join(ENV["XDG_RUNTIME_DIR"]?.presence || Paths.config_dir, FILE)
      end

      # `path` when it fits; otherwise a refusal that says by how much.
      def self.check!(path : String) : String
        return path if path.bytesize < LIMIT
        raise Refused.new("the control socket path #{path} is #{path.bytesize} bytes, and this system allows " \
                          "#{LIMIT - 1} for a socket; set #{ENV_VAR} to a shorter path")
      end
    end
  end
end
