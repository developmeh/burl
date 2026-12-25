require "./support/channel_rig"
require "../src/burl/cli"
require "../src/burl/phone_pair"

# Plan 2622, CH7: what a burl sends to a computer that is not updated, to one
# that answers under another key than the one kept, and what it does when a
# connection is cut. Helpers are prefixed `ccs_`.

private alias CcsClient = Burl::Serve::Client

private CCS_CODE  = "482913"
private CCS_TOKEN = "the-link-token"
private CCS_TITLE = "Notes nobody else reads"

# A notebook on disk, open, for the verbs that send one.
private def ccs_copy(text : String = "One line.", & : Burl::Database, String ->)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, CCS_TITLE, body: text)
    db.save
    copy = File.tempname("ccs-copy", ".burl")
    begin
      db.publish_snapshot_to(copy)
      yield db, note.stable_id
    ensure
      File.delete?(copy)
    end
  end
end

private def ccs_file(db : Burl::Database, &)
  copy = File.tempname("ccs-sent", ".burl")
  begin
    db.publish_snapshot_to(copy)
    yield copy
  ensure
    File.delete?(copy)
  end
end

# A phone's record for the home at `url`, bound to `dir`.
private def ccs_pairing(dir : String, url : String, home : Burl::Identity::DeviceSigner, pair : Burl::Serve::HostKeyPair) : Burl::PhoneEngine::Paired
  host = Burl::PhoneEngine::PairedHost.new(pair.fingerprint, url, pair.fingerprint, home.root.fingerprint, 1_800_000_000_i64)
  paired = Burl::PhoneEngine::Paired.new(home.root.fingerprint, "nixos", home.root.public_key, pair.fingerprint, url,
    Time.utc(2026, 12, 22), "a1" * 16, [host])
  Burl::PhoneEngine.keep_record!(dir, paired)
  Burl::PhoneEngine.bind!(File.join(dir, "notebook"), paired, dir)
  paired
end

# A computer met before, by its key.
private def ccs_met(pair : Burl::Serve::HostKeyPair) : CcsClient::Identity
  CcsClient::Identity.new(nil, pair.fingerprint, "nixos", public_key: pair.public_key)
end

# The header names of one HTTP request, as it was sent.
private def ccs_headers(request : String) : Array(String)
  request.partition("\r\n\r\n")[0].lines.skip(1).map(&.partition(':')[0])
end

private def ccs_same_files(dir : String, &)
  read = -> { Dir.glob(File.join(dir, "**", "known_host*")).sort!.map { |path| {path, File.read(path)} } }
  before = read.call
  yield
  read.call.should eq(before)
end

describe "a computer that has not updated (plan 2622, CH7)" do
  # Each verb, at a listener that answers as such a computer does and keeps
  # every byte. All it is asked is `GET /nonce`, which carries nothing.
  it "is sent no code, link, signature, name or text by any verb" do
    ChannelRig.config do |dir|
      ccs_copy do |db, stable_id|
        phone, home = ChannelRig.signer("Galaxy S24"), ChannelRig.signer("nixos")
        ccs_file(db) do |file|
          ByteKeeper.open do |url, keeper|
            pair = Burl::Serve::HostKeyPair.generate
            ccs_pairing(dir, url, home, pair)
            signed = CcsClient::Signed.new(phone, pair.fingerprint, "nixos")
            link = CcsClient::Bearer.new(CCS_TOKEN, "0" * 64)
            root = db.merkle.root_hash.not_nil!
            pulled = File.join(dir, "pulled.burl")
            verbs = {
              "Pull"               => -> { CcsClient.authenticate(url, CCS_CODE); nil },
              "Pull by link"       => -> { CcsClient.authenticate(url, link); nil },
              "Pull with no code"  => -> { CcsClient.authenticate(url, signed, roots: [home.root]); nil },
              "roots"              => -> { CcsClient.roots(url, CCS_CODE); nil },
              "the whole notebook" => -> { CcsClient.fetch(url, CCS_CODE, pulled); nil },
              "Send"               => -> { CcsClient.send(url, CCS_CODE, file); nil },
              "Send with no code"  => -> { CcsClient.send(url, signed, file); nil },
              "Send what differs"  => -> { CcsClient.send_up(url, CCS_CODE, db, [root]); nil },
              "sync's tree"        => -> { CcsClient.sync_tree(url, signed, [root], [] of String); nil },
              "sync's copy"        => -> { CcsClient.fork(url, signed, stable_id, pulled); nil },
              "Pair"               => -> { CcsClient.pair_home(url, CCS_CODE, met: ccs_met(pair)); nil },
              "Add a person"       => -> { CcsClient.person_home(url, CCS_CODE); nil },
              "the phone's Pair"   => -> { Burl::PhoneEngine.pair_meet(url, CCS_CODE); nil },
              "the phone's Offer"  => -> { Burl::PhoneEngine.offer(url, CCS_CODE); nil },
              "the phone's Pull"   => -> { Burl::PhoneEngine.pull_first(url, CCS_CODE, stable_id, pulled); nil },
              "Change the address" => -> { Burl::PhoneEngine.move_address(File.join(dir, "notebook"), dir, url, phone); nil },
            }
            ccs_same_files(dir) do
              verbs.each do |name, ask|
                asked = keeper.plain.size
                stopped = begin
                  ask.call
                  nil
                rescue ex : CcsClient::OlderHome | CcsClient::HomeNeedsUpdate
                  ex
                end
                {name, stopped.nil?}.should eq({name, false})
                stopped.not_nil!.message.to_s.should start_with("Update burl on ")
                # The control: it was reached, and asked the one question.
                {name, keeper.plain.size > asked}.should eq({name, true})
              end
              connected = Burl::PhoneEngine.connect(url, CCS_CODE, dir, phone)
              connected.stop.should eq("Update burl on 127.0.0.1, then add it again.")
            end
            keeper.plain.map(&.lines.first).uniq!.should eq(["GET /nonce HTTP/1.1"])
            keeper.plain.each do |request|
              (ccs_headers(request) - %w(Host User-Agent Accept-Encoding Connection)).should be_empty
              request.partition("\r\n\r\n")[2].should be_empty
            end
            secrets = {CCS_CODE, CCS_TOKEN, phone.root.fingerprint, "Galaxy S24", CCS_TITLE, stable_id, root}
            secrets.each { |secret| {secret, keeper.includes?(secret)}.should eq({secret, false}) }
            File.exists?(pulled).should be_false
            # The same listener does keep a code that is sent.
            HTTP::Client.get("#{url}/roots", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => CCS_CODE})
            keeper.includes?(CCS_CODE).should be_true
          end
        end
      end
    end
  end

  it "is not even asked for a link that names no key" do
    ByteKeeper.open do |url, keeper|
      expect_raises(CcsClient::OlderHome) { CcsClient.authenticate(url, CcsClient::Bearer.new(CCS_TOKEN)) }
      keeper.kept.should be_empty
    end
  end

  # A key that is none reads as no key: such a link is never good at whoever
  # answers.
  it "is not even asked for a link whose key is no key" do
    good = "ab" * 32
    CcsClient::Bearer.from_link("#{CCS_TOKEN}?key=#{good}").key.should eq(good)
    ByteKeeper.open(pair: Burl::Serve::HostKeyPair.generate) do |url, keeper|
      {good[0, 63], good + "0", "zz" * 32, good.upcase, "#{good}%0a", "", "v2:abc"}.each do |key|
        link = CcsClient::Bearer.from_link("#{CCS_TOKEN}?key=#{key}")
        {key, link.token, link.key}.should eq({key, CCS_TOKEN, nil})
        expect_raises(CcsClient::OlderHome) { CcsClient.authenticate(url, link) }
      end
      keeper.kept.should be_empty
    end
  end

  it "is asked under the path of the one notebook of several" do
    ByteKeeper.open do |url, keeper|
      expect_raises(CcsClient::OlderHome) { CcsClient.authenticate("#{url}/n/recipes", CCS_CODE) }
      keeper.plain.map(&.lines.first).should eq(["GET /n/recipes/nonce HTTP/1.1"])
    end
  end

  # What answers with no nonce is no burl, and is not told of as one.
  it "is told from a computer that is no burl" do
    nothing = ->(_asked : String) { "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
    ByteKeeper.open(nothing) do |url, keeper|
      expect_raises(CcsClient::Unreachable) { CcsClient.authenticate(url, CCS_CODE) }
      keeper.includes?(CCS_CODE).should be_false
    end
  end
end

describe "a computer that answers under another key than the one kept (plan 2622, CH7)" do
  it "is sent nothing at all with a code or a link" do
    ChannelRig.config do |dir|
      kept = Burl::Serve::HostKeyPair.generate
      Burl::Serve::KnownHosts.pin!("127.0.0.1", kept.fingerprint)
      ByteKeeper.open(pair: Burl::Serve::HostKeyPair.generate) do |url, keeper|
        ccs_copy do |db, _|
          ccs_file(db) do |file|
            link = CcsClient::Bearer.new(CCS_TOKEN, kept.public_key.hexstring)
            ccs_same_files(dir) do
              expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.authenticate(url, CCS_CODE) }
              expect_raises(CcsClient::ReplyNotProved) { CcsClient.authenticate(url, link) }
              expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.roots(url, CCS_CODE) }
              expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.send(url, CCS_CODE, file) }
              expect_raises(CcsClient::ReplyNotProved) { CcsClient.pair_home(url, CCS_CODE, met: ccs_met(kept)) }
              expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.person_home(url, CCS_CODE) }
            end
          end
        end
        keeper.kept.size.should eq(6)
        keeper.kept.sum(&.size).should eq(0)
      end
    end
  end

  # The new key a listed row shows, where none is kept for the address.
  it "is sent nothing at all by Add a person when a listed row shows another key" do
    ChannelRig.config do
      ByteKeeper.open(pair: Burl::Serve::HostKeyPair.generate) do |url, keeper|
        listed = Burl::Serve::HostKeyPair.generate.fingerprint
        expect_raises(CcsClient::OtherHost) { CcsClient.person_home(url, CCS_CODE, expect: listed) }
        keeper.kept.size.should eq(1)
        keeper.kept.sum(&.size).should eq(0)
      end
    end
  end

  # A paired asker may meet a new key its home's root signed for, and that
  # signature comes in the answer, so it does ask.
  it "is sent by a paired asker its root's fingerprint and a signature, and no name, code or text" do
    ChannelRig.config do
      Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKeyPair.generate.fingerprint)
      phone = ChannelRig.signer("Galaxy S24")
      signed = CcsClient::Signed.new(phone, Burl::Serve::HostKeyPair.generate.fingerprint, "nixos")
      ByteKeeper.open(pair: Burl::Serve::HostKeyPair.generate) do |url, keeper|
        expect_raises(CcsClient::Refused) { CcsClient.authenticate(url, signed) }
        keeper.plain.map(&.lines.first).should eq(["GET /nonce HTTP/1.1", "GET /host HTTP/1.1"])
        nonce, host = keeper.plain
        every = %w(Host User-Agent Accept-Encoding Connection)
        (ccs_headers(nonce) - every).should be_empty
        (ccs_headers(host) - every).sort!.should eq([Burl::Serve::Host::NONCE_HEADER, Burl::Serve::SignedRequest::SIGNER_HEADER,
                                                     Burl::Serve::SignedRequest::SIGNATURE_HEADER,
                                                     Burl::Serve::SignedRequest::NONCE_HEADER].sort!)
        {nonce, host}.each(&.partition("\r\n\r\n")[2].should(be_empty))
        keeper.includes?("Galaxy S24").should be_false
      end
    end
  end

  # What a paired asker signs names the key that answered it, so whoever
  # passes the request on to its home gets nothing with it.
  it "cannot use a paired asker's signature at its home" do
    ChannelRig.config do
      ChannelRig.home do |home|
        between = StandIn.on_channel do |context|
          headers = context.request.headers.dup
          {"Content-Length", "Accept-Encoding", "Connection"}.each { |name| headers.delete(name) }
          answer = OnChannel.exec(context.request.method, "#{home.url}#{context.request.resource}", headers: headers)
          context.response.status_code = answer.status_code
          context.response.print(answer.body)
        end
        port = between.bind_tcp("127.0.0.1", 0).port
        spawn { between.listen }
        Fiber.yield
        begin
          refused = expect_raises(CcsClient::Refused) { CcsClient.authenticate("http://127.0.0.1:#{port}", home.signed, roots: [home.signer.root]) }
          refused.status.should eq(401)
          CcsClient.authenticate(home.url, home.signed, roots: [home.signer.root])[0].meeting.not_nil!.new_key?.should be_true
        ensure
          between.close
        end
      end
    end
  end

  it "is met again once the line the message names is removed" do
    ChannelRig.config do
      ChannelRig.home do |home|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKeyPair.generate.fingerprint)
        stop = expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.authenticate(home.url, home.gate.code) }
        named = stop.message.to_s.match!(/remove the 127\.0\.0\.1 line from (\S+)/)[1]
        File.write(named, File.read_lines(named).reject(&.starts_with?("127.0.0.1 ")).join { |line| "#{line}\n" })
        CcsClient.authenticate(home.url, home.gate.code)[1].should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should eq(home.pair.fingerprint)
      end
    end
  end
end

describe "a signed request before its computer was identified (plan 2622, CH7)" do
  # Only the first request, `GET /host`, may meet whoever answers.
  it "is not sent, by any verb, for a pairing or for a computer known by an old key" do
    ChannelRig.config do |dir|
      ccs_copy do |db, stable_id|
        phone, home = ChannelRig.signer("Galaxy S24"), ChannelRig.signer("nixos")
        ccs_file(db) do |file|
          pair = Burl::Serve::HostKeyPair.generate
          ByteKeeper.open(pair: pair) do |url, keeper|
            ccs_pairing(dir, url, home, pair)
            paired = Burl::PhoneEngine.credential(File.join(dir, "notebook"), dir, phone, url)
            old_name = CcsClient::Signed.new(phone, Burl::Serve::HostKey.generate.fingerprint, "nixos")
            root, pulled = db.merkle.root_hash.not_nil!, File.join(dir, "pulled.burl")
            {paired, old_name}.each do |signed|
              verbs = {
                "send"      => -> { CcsClient.send(url, signed, file); nil },
                "send_up"   => -> { CcsClient.send_up(url, signed, db, [root]); nil },
                "fork"      => -> { CcsClient.fork(url, signed, stable_id, pulled); nil },
                "fresh?"    => -> { CcsClient.fresh?(url, signed, stable_id, "x"); nil },
                "sync_ack"  => -> { CcsClient.sync_ack(url, signed, stable_id, "x"); nil },
                "sync_tree" => -> { CcsClient.sync_tree(url, signed, [root], [] of String); nil },
                "roots"     => -> { CcsClient.roots(url, signed); nil },
                "fetch"     => -> { CcsClient.fetch(url, signed, pulled); nil },
                "blob?"     => -> { CcsClient.blob?(url, signed, "0" * 64); nil },
              }
              verbs.each { |name, ask| {name, ccs_raised(&ask).class}.should eq({name, ArgumentError}) }
            end
            keeper.kept.should be_empty
            # The control: the first request does go there.
            expect_raises(CcsClient::Refused) { CcsClient.identify(url, paired) }
            keeper.plain.map(&.lines.first).should eq(["GET /nonce HTTP/1.1", "GET /host HTTP/1.1"])
          end
        end
      end
    end
  end
end

describe "a pairing request (plan 2622, CH7)" do
  # Each carries a code, a token or a signature.
  it "is not sent without the key its computer was met under" do
    me, home = ChannelRig.signer("laptop"), ChannelRig.signer("nixos").root
    unmet = CcsClient::PairHome.new(home, nil, "0" * 32)
    machine = CcsClient::PairTicket.new("1", "poll", home, Bytes.new(64))
    person = CcsClient::PersonTicket.new("1", "poll", home)
    keyless = CcsClient::Identity.new(nil, "v2:none", "nixos")
    verbs = {
      "pair_home"      => ->(url : String) { CcsClient.pair_home(url, CCS_CODE, met: keyless); nil },
      "pair_request"   => ->(url : String) { CcsClient.pair_request(url, me, spec_checked(unmet)); nil },
      "pair_poll"      => ->(url : String) { CcsClient.pair_poll(url, machine, me.root.fingerprint); nil },
      "person_request" => ->(url : String) { CcsClient.person_request(url, CCS_CODE, me, unmet); nil },
      "person_poll"    => ->(url : String) { CcsClient.person_poll(url, person); nil },
      "person_answer"  => ->(url : String) { CcsClient.person_answer(url, person, allowed: true); nil },
    }
    ByteKeeper.open(pair: Burl::Serve::HostKeyPair.generate) do |url, keeper|
      verbs.each { |name, ask| {name, ccs_raised { ask.call(url) }.class}.should eq({name, ArgumentError}) }
      keeper.kept.should be_empty
    end
  end

  it "keeps what its computer was met with when another word is asked for" do
    met = CcsClient::PairHome.new(ChannelRig.signer("nixos").root, "a1" * 16, "0" * 32, 1, nonce: "b2" * 16, answered_by: Bytes.new(32, 7_u8))
    asking = met.asking(4)
    asking.position.should eq(4)
    {asking.root, asking.notebook, asking.ask, asking.nonce, asking.statement, asking.answered_by}.should eq(
      {met.root, met.notebook, met.ask, met.nonce, met.statement, met.answered_by})
  end
end

private def ccs_link(home : ChannelRig::Home, key : String = home.pair.public_key.hexstring) : CcsClient::Bearer
  CcsClient::Bearer.new(home.host.import_tokens.mint, key)
end

describe "an import link and the key kept for its computer (plan 2622, CH7)" do
  it "replaces an old key kept alone when the link's key answers, and the person is told" do
    ChannelRig.config do
      ChannelRig.home do |home|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKey.generate.fingerprint)
        identity, verdict = CcsClient.authenticate(home.url, ccs_link(home))
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        identity.meeting.not_nil!.learned?.should be_true
        CcsClient.new_key_line("nixos").should eq("nixos has a new key, kept now.")
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should eq(home.pair.fingerprint)
        # The line has no root: a link says nothing about whose the key is.
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!.root.should be_nil
      end
    end
  end

  # So a pull with no code does not go on because of it.
  it "keeps a line that is not enough for a pull with no code" do
    ChannelRig.config do
      ChannelRig.home do |home|
        CcsClient.authenticate(home.url, ccs_link(home))
        expect_raises(CcsClient::HomeNotSigned) { CcsClient.authenticate(home.url, home.signed) }
        expect_raises(CcsClient::HomeNotSigned) do
          CcsClient.authenticate(home.url, home.signed, roots: [ChannelRig.signer("another computer").root])
        end
        # Its own root's word for the key is.
        CcsClient.authenticate(home.url, home.signed, roots: [home.signer.root])[0].meeting.not_nil!.new_key?.should be_true
      end
    end
  end

  it "stops when another key answers than the link's, and the kept key stays" do
    ChannelRig.config do |dir|
      ChannelRig.home do |home|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKey.generate.fingerprint)
        link = ccs_link(home, Burl::Serve::HostKeyPair.generate.public_key.hexstring)
        ccs_same_files(dir) { expect_raises(CcsClient::ReplyNotProved) { CcsClient.authenticate(home.url, link) } }
        # The token was not sent, so it is still good.
        home.host.import_tokens.outstanding?(link.token).should be_true
      end
    end
  end

  it "never replaces a new key that is kept, whatever the link names" do
    ChannelRig.config do |dir|
      ChannelRig.home do |home|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKeyPair.generate.fingerprint)
        ccs_same_files(dir) { expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.authenticate(home.url, ccs_link(home)) } }
      end
    end
  end

  it "stops at a computer that sends another old key than the one kept, though the link's key answers" do
    ChannelRig.config do |dir|
      key = Burl::Serve::HostKey.generate
      server = StandIn.on_channel(key.pair) do |context|
        nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]
        context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce)
        context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = key.pair.sign_reply("GET", "/host", 200, nonce)
        context.response.print({v: 1, key: key.hex, name: "nixos", host_public_key: Base64.strict_encode(key.pair.public_key)}.to_json)
      end
      port = server.bind_tcp("127.0.0.1", 0).port
      spawn { server.listen }
      Fiber.yield
      begin
        link = CcsClient::Bearer.new(CCS_TOKEN, key.pair.public_key.hexstring)
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKey.generate.fingerprint)
        ccs_same_files(dir) { expect_raises(Burl::Serve::KnownHosts::Mismatch) { CcsClient.authenticate("http://127.0.0.1:#{port}", link) } }
        # The control: with its own old key kept, it goes on.
        File.write(Burl::Serve::KnownHosts.path, "127.0.0.1 #{key.fingerprint}\n")
        CcsClient.authenticate("http://127.0.0.1:#{port}", link)[1].should eq(Burl::Serve::KnownHosts::Verdict::Matched)
      ensure
        server.close
      end
    end
  end

  it "sends the link's own token and nothing of the asker's" do
    ChannelRig.config do
      pair = Burl::Serve::HostKeyPair.generate
      ByteKeeper.open(pair: pair) do |url, keeper|
        expect_raises(CcsClient::Refused) { CcsClient.authenticate(url, CcsClient::Bearer.new(CCS_TOKEN, pair.public_key.hexstring)) }
        request = keeper.plain.first
        request.lines.should contain("Authorization: Bearer #{CCS_TOKEN}")
        (ccs_headers(request) - %w(Host User-Agent Accept-Encoding Connection)).sort!.should eq(["Authorization", Burl::Serve::Host::NONCE_HEADER].sort!)
      end
    end
  end
end

describe "a connection that is cut (plan 2622, CH7)" do
  # An updated computer turns the plain question away, so a cut handshake is
  # never told as a computer to update.
  it "in the handshake says there is no answer, not that the computer is old" do
    ChannelRig.config do
      ChannelRig.home do |home|
        with_cut(home.url, up: 40, first: 1) do |url|
          expect_raises(CcsClient::Unreachable) { CcsClient.authenticate(url, home.gate.code) }
          CcsClient.authenticate(url, home.gate.code)[0].public_key.should eq(home.pair.public_key)
        end
      end
    end
  end

  it "in the answer's headers or body is told as a lost connection" do
    ["", "HTTP/1.1 200 OK\r\nContent-Le", "HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n{\"v\":1,"].each do |sent|
      ByteKeeper.open(->(_asked : String) { sent }, Burl::Serve::HostKeyPair.generate, closes: true) do |url, _|
        ccs_raised { CcsClient.identify(url, CCS_CODE) }.should be_a(IO::Error)
      end
    end
  end

  # Not an end but bytes the channel cannot read, as a connection that is
  # changed on its way brings them.
  it "is told as a lost connection where the channel breaks in the middle of the answer" do
    server = TCPServer.new("127.0.0.1", 0)
    pair = Burl::Serve::HostKeyPair.generate
    spawn do
      while tcp = server.accept?
        begin
          channel = StandIn.accept(tcp, pair)
          HTTP::Request.from_io(channel)
          channel << "HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n{\"v\":1,"
          channel.flush
          tcp.write(Bytes.new(64, 0xff_u8))
          tcp.flush
          tcp.close
        rescue IO::Error | OpenSSL::Error
        end
      end
    end
    begin
      ccs_raised { CcsClient.identify("http://127.0.0.1:#{server.local_address.port}", CCS_CODE) }.should be_a(IO::Error)
    ensure
      server.close
    end
  end

  it "in the answer to a file that went whole says that it may have arrived" do
    sent = "HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n{\"nothing_to_do\":true"
    ByteKeeper.open(->(_asked : String) { sent }, Burl::Serve::HostKeyPair.generate, closes: true) do |url, keeper|
      small = File.tempname("ccs-small")
      begin
        File.write(small, "x" * 200)
        expect_raises(CcsClient::Dropped, "It may have merged it") { CcsClient.send(url, CCS_CODE, small) }
        keeper.kept.size.should eq(1)
      ensure
        File.delete?(small)
      end
    end
  end

  it "while a file is sent says whether all of it went" do
    ByteKeeper.open(->(_asked : String) { "" }, Burl::Serve::HostKeyPair.generate, closes: true) do |url, _|
      small, large = File.tempname("ccs-small"), File.tempname("ccs-large")
      begin
        File.write(small, "x" * 200)
        File.write(large, Random::Secure.random_bytes(32 * 1024 * 1024))
        expect_raises(CcsClient::Dropped) { CcsClient.send(url, CCS_CODE, small) }
        expect_raises(CcsClient::Interrupted) { CcsClient.send(url, CCS_CODE, large) }
      ensure
        File.delete?(small)
        File.delete?(large)
      end
    end
  end

  # The whole file follows then, which says what became of it.
  it "while what differs is sent leaves the answer to the whole file" do
    ByteKeeper.open(->(_asked : String) { "" }, Burl::Serve::HostKeyPair.generate, closes: true) do |url, _|
      ccs_copy { |db, _| CcsClient.send_up(url, CCS_CODE, db, [db.merkle.root_hash.not_nil!]).should be_nil }
    end
  end

  it "while a notebook is fetched keeps what arrived, and the next pull goes on from there" do
    ChannelRig.config do |dir|
      ChannelRig.home do |home|
        Burl::Notes.new(home.db.db).create(nil, "Long", body: Random::Secure.hex(400_000))
        home.db.save
        code = home.gate.code
        whole = CcsClient.fetch(home.url, code, File.join(dir, "whole.burl"), gzip: false)
        path = File.join(dir, "cut.burl")
        with_cut(home.url, down: 300_000) do |url|
          expect_raises(CcsClient::Incomplete) { CcsClient.fetch(url, code, path, gzip: false) }
        end
        File.exists?(path).should be_false
        done = CcsClient.fetch(home.url, code, path, gzip: false)
        done.resumed_from.should be > 0
        {done.bytes, done.digest}.should eq({whole.bytes, whole.digest})
      end
    end
  end
end

private def ccs_raised(&) : Exception?
  yield
  nil
rescue ex
  ex
end
