require "./spec_helper"
require "../src/burl/serve"

# A post to `/session` or `/receive` is taken from this host's own page, or
# from a program that is no browser.

private NOT_OWN = Burl::Serve::Host::NOT_OWN_PAGE

private def own_page_host(router : Bool = false, &)
  with_test_db do |db|
    gate = Burl::Serve::Gate.new(on_demand: true)
    gate.show!
    host = Burl::Serve::Host.new(db, gate, log: nil, router: router, receive_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, "http://127.0.0.1:#{URI.parse(host.base_url).port}"
    ensure
      host.close
    end
  end
end

private def said(headers : Hash(String, String)) : HTTP::Headers
  HTTP::Headers.new.tap { |all| headers.each { |name, value| all[name] = value } }
end

# The headers a browser may send, and whether the post is taken. `own` is the
# address of the host's own page.
private def own_page_cases(own : String) : Array({Hash(String, String), Bool})
  port = own.split(':').last
  [
    {({} of String => String), true},
    { {"Sec-Fetch-Site" => "same-origin"}, true },
    { {"Sec-Fetch-Site" => "same-site"}, false },
    { {"Sec-Fetch-Site" => "cross-site"}, false },
    { {"Sec-Fetch-Site" => "none"}, false },
    { {"Origin" => own}, true },
    { {"Origin" => "http://127.0.0.1:1#{port}"}, false },
    { {"Origin" => "http://127.0.0.1"}, false },
    { {"Origin" => "http://example.com"}, false },
    { {"Origin" => "http://example.com:#{port}"}, false },
    { {"Origin" => "null"}, false },
    { {"Origin" => ""}, false },
    # A web server in front may change `Host`; the first header decides.
    { {"Sec-Fetch-Site" => "same-origin", "Origin" => "https://notes.example"}, true },
    { {"Sec-Fetch-Site" => "same-site", "Origin" => own}, false },
  ]
end

describe "a post to a host, and the page it came from" do
  it "signs in from the host's own page or with neither header, and from no other page" do
    own_page_cases("http://127.0.0.1:1").size.times do |i|
      # A code signs in once, so each case has a host of its own.
      own_page_host do |host, gate, own|
        headers, taken = own_page_cases(own)[i]
        response = OnChannel.post("#{host.base_url}/session", headers: said(headers), form: {"code" => gate.code})
        {headers, response.status_code}.should eq({headers, taken ? 303 : 403})
        response.body.includes?(HTML.escape(NOT_OWN)).should eq(!taken)
        response.headers.has_key?("Set-Cookie").should eq(taken)
        response.headers["Connection"]?.should eq("close") unless taken
      end
    end
  end

  it "counts no try and lists no use for one from another page" do
    own_page_host do |host, gate, _|
      5.times do
        OnChannel.post("#{host.base_url}/session", headers: said({"Origin" => "http://example.com"}), form: {"code" => "000000"}).status_code.should eq(403)
      end
      gate.failures.should eq(0)
      host.code_uses.empty?.should be_true
      OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code}).status_code.should eq(303)
    end
  end

  it "takes a notebook from the host's own page or with neither header, and from no other page" do
    own_page_host do |host, gate, own|
      signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code})
      cookie = signed_in.headers["Set-Cookie"].split(';').first
      own_page_cases(own).each do |headers, taken|
        asked = said(headers)
        asked["Cookie"] = cookie
        response = OnChannel.post("#{host.base_url}/receive", headers: asked, body: "not a notebook")
        (response.status_code == 403 && response.body.includes?(NOT_OWN)).should eq(!taken)
        response.headers["Connection"]?.should eq("close") unless taken
      end
    end
  end

  it "asks before it reads the body or whether anyone is signed in" do
    own_page_host do |host, _, _|
      response = OnChannel.post("#{host.base_url}/receive", headers: said({"Origin" => "http://example.com"}), body: "not a notebook")
      response.status_code.should eq(403)
      OnChannel.post("#{host.base_url}/receive", body: "not a notebook").status_code.should eq(401)
    end
  end

  it "takes what a browser on the network posts: plain http, an address and a port in both, no other header" do
    own_page_host do |_, gate, own|
      browser = HTTP::Client.new(URI.parse(own))
      begin
        sent = said({"Host" => URI.parse(own).authority.not_nil!, "Origin" => own})
        signed_in = browser.post("/session", headers: sent, form: {"code" => gate.code})
        signed_in.status_code.should eq(303)
        sent["Cookie"] = signed_in.headers["Set-Cookie"].split(';').first
        sent.delete("Content-Type")
        browser.post("/receive", headers: sent, body: "not a notebook").body.should_not contain(NOT_OWN)
        sent["Origin"] = "http://127.0.0.1:1"
        browser.post("/receive", headers: sent, body: "not a notebook").body.should contain(NOT_OWN)
      ensure
        browser.close
      end
    end
  end

  it "asks for no referrer policy on the pages with the forms, so a browser names them in Origin" do
    own_page_host do |host, gate, _|
      form = OnChannel.get("#{host.base_url}/")
      signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code})
      cookie = said({"Cookie" => signed_in.headers["Set-Cookie"].split(';').first})
      home = OnChannel.get("#{host.base_url}/", headers: cookie)
      {form.body.includes?("burl-login"), home.body.includes?("burl-receive")}.should eq({true, true})
      {form, home}.each do |page|
        page.headers.has_key?("Referrer-Policy").should be_false
        page.body.downcase.should_not contain("referrer")
      end
    end
  end

  it "compares the address without case, and reads one with no scheme as another page" do
    own = HTTP::Headers{"Host" => "Desk.local:7373", "Origin" => "http://desk.local:7373"}
    Burl::Serve::Host.own_page?(own).should be_true
    own["Origin"] = "desk.local:7373"
    Burl::Serve::Host.own_page?(own).should be_false
  end
end
