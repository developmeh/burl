require "./spec_helper"
require "./support/channel_rig"

# Plan 2622, CH8: what a computer that serves answers off the channel. A
# browser gets its pages. A burl is told it is too old, and what it sent is
# used up. Helpers are prefixed `clr_`.

private alias CLR = Burl::Serve::Host

private def clr_ask(home : ChannelRig::Home, method : String, path : String, headers : HTTP::Headers = HTTP::Headers.new,
                    body : String? = nil) : HTTP::Client::Response
  HTTP::Client.exec(method, "#{home.url}#{path}", headers: headers, body: body)
end

# What only a burl sends, each alone.
private def clr_credentials(home : ChannelRig::Home) : Array(HTTP::Headers)
  [home.code, HTTP::Headers{"Authorization" => "Bearer #{home.host.import_tokens.mint}"},
   HTTP::Headers{Burl::Serve::SignedRequest::SIGNER_HEADER => home.phone.root.fingerprint},
   HTTP::Headers{CLR::PAIR_POLL_HEADER => "p"}]
end

private def clr_too_old(home : ChannelRig::Home) : String
  name = JSON.parse(OnChannel.get("#{home.url}/host", headers: home.code).body)["name"].as_s
  "Your burl is too old for #{name}. Update it, then try again.\n"
end

# A request as it reaches the host from the address `from`, in clear.
private def clr_from(home : ChannelRig::Home, from : String, headers : HTTP::Headers, path : String = "/roots") : Int32
  request = HTTP::Request.new("GET", path, headers)
  request.remote_address = Socket::IPAddress.new(from, 50_000)
  response = HTTP::Server::Response.new(IO::Memory.new)
  home.host.call(HTTP::Server::Context.new(request, response))
  response.status_code
end

describe "a burl that asks with no channel (plan 2622, CH8)" do
  it "is told it is too old at every route, by GET and by POST, whatever it is admitted by" do
    ChannelRig.home do |home|
      said = clr_too_old(home)
      before = {home.db.merkle.root_hash, home.db.published_copies.size}
      routes = CLR::ROUTES.map(&.sub(":hash", "0" * 64).sub(":id", "1"))
      routes.each do |route|
        {"GET", "POST"}.each do |method|
          clr_credentials(home).each do |headers|
            answer = clr_ask(home, method, route, headers, method == "POST" ? "{}" : nil)
            {method, route, answer.status_code, answer.body}.should eq({method, route, 426, said})
          end
        end
      end
      {home.db.merkle.root_hash, home.db.published_copies.size}.should eq(before)
      home.host.pair_requests.should be_empty
    end
  end

  it "is told so with no credential, where a browser has nothing to ask" do
    ChannelRig.home do |home|
      note = "note=#{home.note.stable_id}"
      gets = {"/nonce", "/roots", "/titles", "/file/#{"0" * 64}", "/fresh?#{note}&have=x", "/pair", "/pair/1"}
      posts = {"/fork?#{note}", "/sync?#{note}", "/sync/ack", "/sync/tree", "/sync/up", "/sync/up/file", "/pair"}
      gets.each { |path| {path, clr_ask(home, "GET", path).status_code}.should eq({path, 426}) }
      posts.each { |path| {path, clr_ask(home, "POST", path, body: "{}").status_code}.should eq({path, 426}) }
    end
  end

  # A route is a browser's only when it is listed, so a new one is turned
  # away until somebody lists it.
  it "is told so, with no credential, at every route that is not listed as a browser's" do
    ChannelRig.home do |home|
      open = CLR::BROWSER_ROUTES.map(&.[1]) + {"/host"}
      closed = CLR::ROUTES.reject { |route| open.includes?(route) }.map(&.sub(":hash", "0" * 64).sub(":id", "1"))
      closed.should_not be_empty
      closed.each do |route|
        {"GET", "POST"}.each do |method|
          {method, route, clr_ask(home, method, route, body: method == "POST" ? "{}" : nil).status_code}.should eq({method, route, 426})
        end
      end
    end
  end

  # Everything the notebook's page asks for or links to is listed.
  it "is not what the notebook's page asks for" do
    ChannelRig.home do |home|
      signed_in = clr_ask(home, "POST", "/session", HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, "code=#{home.gate.code}")
      page = clr_ask(home, "GET", "/", HTTP::Headers{"Cookie" => signed_in.headers["Set-Cookie"].split(';').first}).body
      asked = page.scan(/<a href="([^"]+)"/).map { |found| {"GET", found[1]} } + page.scan(/action="([^"]+)"/).map { |found| {"POST", found[1]} }
      asked.should contain({"GET", "/burl"})
      asked.should contain({"POST", "/receive"})
      asked.each { |ask| {ask, CLR::BROWSER_ROUTES.includes?(ask)}.should eq({ask, true}) }
    end
  end

  it "has its code used up, so whoever read it on the way cannot use it" do
    ChannelRig.home do |home|
      code = home.code
      2.times { OnChannel.get("#{home.url}/roots", headers: code).status_code.should eq(200) }
      clr_ask(home, "GET", "/roots", code).status_code.should eq(426)
      OnChannel.get("#{home.url}/roots", headers: code).status_code.should eq(401)
    end
  end

  it "has its import link used up" do
    ChannelRig.home do |home|
      bearer = HTTP::Headers{"Authorization" => "Bearer #{home.host.import_tokens.mint}"}
      OnChannel.get("#{home.url}/host", headers: bearer).status_code.should eq(200)
      clr_ask(home, "GET", "/burl", bearer).status_code.should eq(426)
      OnChannel.get("#{home.url}/host", headers: bearer).status_code.should eq(401)
      home.host.import_tokens.outstanding.should eq(0)
    end
  end

  it "is told so for one notebook of several at one address" do
    ChannelRig.home(mount: "/n/recipes") do |home|
      clr_ask(home, "GET", "/n/recipes/roots", home.code).status_code.should eq(426)
      clr_ask(home, "GET", "/n/recipes/roots").status_code.should eq(426)
      clr_ask(home, "GET", "/n/other/roots", home.code).status_code.should eq(404)
    end
  end
end

describe "what stays open with no channel (plan 2622, CH8)" do
  it "is a browser's: the page, the sign-in, the download, the import link and the upload" do
    ChannelRig.home do |home|
      clr_ask(home, "GET", "/").body.should contain("Enter the code")
      form = HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}
      signed_in = clr_ask(home, "POST", "/session", form, "code=#{home.gate.code}")
      signed_in.status_code.should eq(303)
      cookie = HTTP::Headers{"Cookie" => signed_in.headers["Set-Cookie"].split(';').first}
      clr_ask(home, "GET", "/burl", cookie).status_code.should eq(200)
      clr_ask(home, "GET", "/import-link", cookie).headers["Location"].should start_with("burl://import/")
      clr_ask(home, "GET", "/burl").status_code.should eq(401)
      clr_ask(home, "POST", "/receive", body: "x").status_code.should_not eq(426)
      # A sign-in buys the pages, and nothing one burl asks another.
      {"/roots", "/host", "/titles"}.each { |path| {path, clr_ask(home, "GET", path, cookie).status_code}.should eq({path, 426}) }
    end
  end

  # 1.84 looks for the computers it met by a bare `GET /host`.
  it "is also the question whether one is there, which carries nothing" do
    ChannelRig.home { |home| clr_ask(home, "GET", "/host").status_code.should eq(401) }
  end

  it "answers an unknown path or method as before" do
    ChannelRig.home do |home|
      clr_ask(home, "GET", "/nothing").status_code.should eq(401)
      clr_ask(home, "PUT", "/nothing").status_code.should eq(404)
      clr_ask(home, "PUT", "/roots").status_code.should eq(405)
    end
  end
end

describe "a web server on the serving computer (plan 2622, CH8)" do
  it "may pass on what was asked at an https address, and only what says so" do
    ChannelRig.home do |home|
      via = home.code.merge!({CLR::VIA_HTTPS_HEADER => "1"})
      clr_ask(home, "GET", "/roots", via).status_code.should eq(200)
      clr_ask(home, "GET", "/roots", via).status_code.should eq(200)
      clr_ask(home, "GET", "/roots", home.code).status_code.should eq(426)
    end
  end

  # The connection's own address decides, not one a header names.
  it "is let in from the computer itself and from no other address, whatever the headers say" do
    ChannelRig.home do |home|
      via = home.code.merge!({CLR::VIA_HTTPS_HEADER => "1"})
      {"127.0.0.1", "::1", "::ffff:127.0.0.1"}.each { |from| {from, clr_from(home, from, via)}.should eq({from, 200}) }
      says = {"X-Forwarded-For" => "127.0.0.1", "X-Real-IP" => "127.0.0.1", "Forwarded" => "for=127.0.0.1;proto=https",
              "X-Forwarded-Proto" => "https", "Host" => "127.0.0.1"}
      {"192.0.2.7", "172.17.0.1", "fe80::1", "2001:db8::7"}.each do |from|
        {from, clr_from(home, from, via.dup.merge!(says))}.should eq({from, 426})
      end
    end
  end
end

# A `method path` signed by the phone, in the words for the channel or for a
# web server's road; `head` is a push's head, in its own.
private def clr_signed(home : ChannelRig::Home, method : String, path : String, body : String, web_server : Bool,
                       head : Bool = web_server) : HTTP::Headers
  nonce = OnChannel.get("#{home.url}/nonce").body.strip
  name = home.pair.fingerprint
  hash = body.empty? ? Burl::Serve::SignedRequest::EMPTY_BODY : Burl::Serve::SignedRequest.body_sha256(body)
  said = Burl::Serve::SignedRequest.statement(method, path, hash, name, nonce, web_server: web_server)
  headers = Burl::Serve::SignedRequest.headers(home.phone.root.fingerprint, home.phone.sign(said), nonce)
  if method == "POST"
    said = Burl::Serve::SignedRequest.head_statement(method, path, body.bytesize.to_i64, name, nonce, web_server: head)
    headers[Burl::Serve::SignedRequest::HEAD_SIGNATURE_HEADER] = Base64.strict_encode(home.phone.sign(said))
  end
  headers
end

describe "a signed request and the road it was signed for (plan 2622, CH7)" do
  it "is good on that road and not on the other, in both directions" do
    ChannelRig.home do |home|
      {false, true}.each do |web_server|
        on = OnChannel.get("#{home.url}/roots", headers: clr_signed(home, "GET", "/roots", "", web_server))
        on.status_code.should eq(web_server ? 401 : 200)
        via = clr_signed(home, "GET", "/roots", "", web_server).merge!({CLR::VIA_HTTPS_HEADER => "1"})
        clr_ask(home, "GET", "/roots", via).status_code.should eq(web_server ? 200 : 401)
      end
    end
  end

  # The header is anyone's to send, so on the channel it changes nothing.
  it "is told by how it arrived, not by the header" do
    ChannelRig.home do |home|
      {false => 200, true => 401}.each do |web_server, status|
        headers = clr_signed(home, "GET", "/roots", "", web_server).merge!({CLR::VIA_HTTPS_HEADER => "1"})
        OnChannel.get("#{home.url}/roots", headers: headers).status_code.should eq(status)
      end
    end
  end

  it "holds for a push's head as for the request" do
    ChannelRig.home do |home|
      body = {want: [] of String, held: [] of String, format: Burl::Migrate::CURRENT_VERSION}.to_json
      ask = ->(web_server : Bool, head : Bool) do
        headers = clr_signed(home, "POST", "/sync/tree", body, web_server, head)
        OnChannel.post("#{home.url}/sync/tree", headers: headers, body: body).status_code
      end
      ask.call(false, false).should eq(200)
      ask.call(false, true).should eq(401)
      ask.call(true, true).should eq(401)
    end
  end
end
