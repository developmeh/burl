require "./spec_helper"
require "../src/burl/router"

# Plan 1629, SLICE ROUTER-2: where the control socket is, and that a path
# too long for a socket is refused with its length rather than cut.

private def with_env(**pairs, &)
  saved = pairs.keys.map { |key| {key.to_s, ENV[key.to_s]?} }
  pairs.each { |key, value| value ? (ENV[key.to_s] = value) : ENV.delete(key.to_s) }
  begin
    yield
  ensure
    saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
  end
end

describe Burl::Router::SocketPath do
  it "is the override when there is one" do
    with_env(BURL_ROUTER_SOCKET: "/run/elsewhere/router.sock", XDG_RUNTIME_DIR: "/run/user/1000") do
      Burl::Router::SocketPath.default.should eq("/run/elsewhere/router.sock")
    end
  end

  it "is in the runtime directory when there is one" do
    with_env(BURL_ROUTER_SOCKET: nil, XDG_RUNTIME_DIR: "/run/user/1000") do
      Burl::Router::SocketPath.default.should eq("/run/user/1000/burl-router.sock")
    end
  end

  it "falls back to the config directory, which is where macOS keeps it" do
    with_env(BURL_ROUTER_SOCKET: nil, XDG_RUNTIME_DIR: nil, XDG_CONFIG_HOME: "/home/p/.config") do
      Burl::Router::SocketPath.default.should eq("/home/p/.config/burl/burl-router.sock")
    end
  end

  it "ignores an empty override and an empty runtime directory" do
    with_env(BURL_ROUTER_SOCKET: "", XDG_RUNTIME_DIR: "", XDG_CONFIG_HOME: "/home/p/.config") do
      Burl::Router::SocketPath.default.should eq("/home/p/.config/burl/burl-router.sock")
    end
  end

  it "accepts the longest path a socket holds and refuses one byte more, saying by how much" do
    longest = "/" + "a" * (Burl::Router::SocketPath::LIMIT - 2)
    longest.bytesize.should eq(Burl::Router::SocketPath::LIMIT - 1)
    Burl::Router::SocketPath.check!(longest).should eq(longest)

    expect_raises(Burl::Router::Refused, /is #{longest.bytesize + 1} bytes, and this system allows #{longest.bytesize} for a socket; set BURL_ROUTER_SOCKET/) do
      Burl::Router::SocketPath.check!(longest + "a")
    end
  end
end
