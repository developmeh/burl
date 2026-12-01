require "./spec_helper"
require "../src/burl/serve"

# A stand-in for a host that proves its key and then says what it likes:
# security pass 2 (I2) and pass 1 (L3). The real `Host` cannot be made to
# state a notebook id that is not 32 hex digits or to answer with a huge
# body, which is the point of the client reading both defensively.

private def with_stand_in(notebook : String? = nil, pad : Int32 = 0, refusal_pad : Int32 = 0, status_header : String? = nil, &)
  key = Burl::Serve::HostKey.generate
  server = HTTP::Server.new do |context|
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
    context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce)
    case context.request.path
    when "/host"
      context.response.content_type = "application/json"
      context.response.print(JSON.build do |json|
        json.object do
          json.field "key", key.hex
          json.field "notebook", notebook if notebook
          json.field "pad", "x" * pad if pad > 0
        end
      end)
    when "/roots"
      context.response.status_code = 500
      context.response.headers[Burl::Serve::Host::STATUS_HEADER] = status_header if status_header
      context.response.print("x" * refusal_pad)
    when Burl::Serve::Host::FRESH_ROUTE
      context.response.status_code = 204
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

describe "the client reads a host's answer defensively" do
  it "keeps a notebook id of 32 lowercase hex digits, as the pair route does (I2, control)" do
    id = "0123456789abcdef0123456789abcdef"
    with_stand_in(notebook: id) do |url|
      Burl::Serve::Client.identify(url, "123456").notebook.should eq(id)
    end
  end

  it "carries no notebook id that is not 32 lowercase hex digits (I2)" do
    ["../../etc/passwd", "0123456789ABCDEF0123456789ABCDEF", "0123456789abcdef", "a" * 33, ""].each do |stated|
      with_stand_in(notebook: stated) do |url|
        Burl::Serve::Client.identify(url, "123456").notebook.should be_nil, "kept #{stated.inspect}"
      end
    end
  end

  it "refuses a /host answer over the cap instead of reading it all (L3)" do
    with_stand_in(pad: Burl::Serve::Client::MAX_ANSWER_TEXT + 1) do |url|
      expect_raises(Burl::Serve::Client::Corrupt, /over #{Burl::Serve::Client::MAX_ANSWER_TEXT} bytes/) do
        Burl::Serve::Client.identify(url, "123456")
      end
    end
  end

  it "reads a /host answer under the cap (L3, control)" do
    with_stand_in(pad: 100_000) do |url|
      Burl::Serve::Client.identify(url, "123456").key.size.should eq(32)
    end
  end

  it "refuses an oversize refusal body instead of reading it all (L3)" do
    with_stand_in(refusal_pad: Burl::Serve::Client::MAX_ANSWER_TEXT + 1) do |url|
      expect_raises(Burl::Serve::Client::Corrupt) do
        Burl::Serve::Client.roots(url, "123456")
      end
    end
  end

  it "reads an answer with no body at all, as a 204 has none (L3, control)" do
    with_stand_in do |url|
      Burl::Serve::Client.fresh?(url, "123456", "n", "h").should be_true
    end
  end

  it "still carries a small refusal's own sentence (L3, control)" do
    with_stand_in(refusal_pad: 40) do |url|
      expect_raises(Burl::Serve::Client::Refused, /#{"x" * 40}/) do
        Burl::Serve::Client.roots(url, "123456")
      end
    end
  end

  # Security pass 1, N3: the host's own status line is the answer unless
  # it spent that line on a filler `200`. A 500 that also carries
  # `X-Burl-Status` is read as the 500 it is.
  it "reads X-Burl-Status only after a filler 200, never over another status (N3)" do
    with_stand_in(status_header: "401 Unauthorized") do |url|
      error = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(url, "123456") }
      error.status.should eq(500)
    end
  end
end
