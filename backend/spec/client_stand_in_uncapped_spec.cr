require "./spec_helper"
require "../src/burl/serve"

# L3's follow-up (security pass 1, fix batch 2): every place the client
# reads a host's answer reads it through `MAX_ANSWER_TEXT`, not to its end.
# A stand-in host answers each route the client calls with a body one byte
# over the cap, so a site that buffers it whole is the one that does not
# refuse it as `Corrupt`.

private OVER = Burl::Serve::Client::MAX_ANSWER_TEXT + 1

# A signer that never has to be right: the stand-in checks no signature.
private class UncappedSigner
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize
    @root = Burl::Identity::Root.new("SHA256:me", Bytes.new(32, 1_u8), "me", "")
  end

  def sign(statement : Bytes) : Bytes
    Bytes.new(64, 2_u8)
  end
end

# Answers every route in `routes` with `status` and an oversize body.
private def with_oversize_host(routes : Hash(String, Int32), &)
  server = StandIn.on_channel do |context|
    if status = routes[context.request.path]?
      context.response.status_code = status
      context.response.print("x" * OVER)
    else
      context.response.status_code = 404
    end
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

private def corrupt(&)
  expect_raises(Burl::Serve::Client::Corrupt, /over #{Burl::Serve::Client::MAX_ANSWER_TEXT} bytes/) { yield }
end

private def home_for_pairing(url : String) : Burl::Serve::Client::PairHome
  Burl::Serve::Client::PairHome.new(Burl::Identity::Root.new(Burl::Identity.fingerprint(Bytes.new(32, 3_u8)), Bytes.new(32, 3_u8), "home", ""), nil, "token",
    answered_by: OnChannel.met(url).public_key)
end

describe "the client caps every answer it buffers (L3 follow-up)" do
  it "refuses an oversize GET /pair answer" do
    with_oversize_host({"/pair" => 200}) do |url|
      corrupt { Burl::Serve::Client.pair_home(url, "123456", met: OnChannel.met(url)) }
    end
  end

  it "refuses an oversize POST /pair answer, accepted or refused" do
    {200, 403}.each do |status|
      with_oversize_host({"/pair" => status}) do |url|
        corrupt { Burl::Serve::Client.pair_request(url, UncappedSigner.new, spec_checked(home_for_pairing(url))) }
      end
    end
  end

  it "refuses an oversize pair poll answer, accepted or refused" do
    {200, 404}.each do |status|
      with_oversize_host({"/pair/abc" => status}) do |url|
        home = home_for_pairing(url)
        ticket = Burl::Serve::Client::PairTicket.new("abc", "poll", home.root, Bytes.new(64), answered_by: home.answered_by)
        corrupt { Burl::Serve::Client.pair_poll(url, ticket, "SHA256:me") }
      end
    end
  end

  it "refuses an oversize signed-request nonce" do
    credential = Burl::Serve::Client::Signed.new(UncappedSigner.new, "SHA256:home")
    {200, 403}.each do |status|
      with_oversize_host({"/nonce" => status}) do |url|
        corrupt { Burl::Serve::Client.identify(url, credential) }
      end
    end
  end

  it "refuses an oversize answer to a Send" do
    with_oversize_host({"/receive" => 200}) do |url|
      File.tempfile("uncapped-send") do |file|
        file.print("a notebook")
        file.flush
        corrupt { Burl::Serve::Client.send(url, "123456", file.path) }
      end
    end
  end

  it "refuses an oversize refusal to an attachment upload" do
    with_test_db do |db|
      bytes = "attachment bytes".to_slice
      note = Burl::Notes.new(db.db).create(title: "Has a file", body: "x", parent_id: nil)
      Burl::Attachments.new(db.db).add(note.id, "pic.png", bytes)
      db.save
      digest = Burl::Attachments.content_digest(bytes)
      server = StandIn.on_channel do |context|
        case context.request.path
        when "/sync/up"
          context.response.status_code = 409
          context.response.print({lacking: [digest]}.to_json)
        when "/sync/up/file"
          context.response.status_code = 500
          context.response.print("x" * OVER)
        else
          context.response.status_code = 404
        end
      end
      address = server.bind_tcp("127.0.0.1", 0)
      spawn { server.listen }
      Fiber.yield
      begin
        corrupt { Burl::Serve::Client.send_up("http://127.0.0.1:#{address.port}", "123456", db, [] of String) }
      ensure
        server.close
      end
    end
  end
end
