require "./spec_helper"
require "../src/burl/serve"
# `IdentitySpecAgent`, a real OpenSSH agent.
require "./identity_spec"

# Plan 1629, LINK-2 (ADR-0059). Found by burl-coordinator on 2026-11-21 at
# master 16610e21: `Identity::Link.statement` signed the two fingerprints
# and no notebook, and `Link.half?` accepted any matching row in the file
# it was asked about. So home's "I link the phone" signature from notebook A is valid
# in notebook B for the same home root, and whoever can write rows into B
# (a code holder's /receive, which unions identity rows and "verifies
# nothing", `Import.union_identity!`) admits the phone there with no Accept.
#
# The first example is the one that was red while the statement named none;
# the rest say what a link now is: scoped to its notebook (and not to a
# process's memory of another), carried by a copy of it, and refused in the
# form it had before, with the words that tell a person to pair again.

private def with_link_agent(&)
  agent = IdentitySpecAgent.new
  begin
    yield agent
  ensure
    agent.close
  end
end

# The status of a signed GET /roots by `phone` at `host`.
private def link_scope_status(host : Burl::Serve::Host, agent : IdentitySpecAgent,
                              phone : Burl::Identity::Root) : Int32
  nonce = HTTP::Client.get("#{host.base_url}/nonce").body.strip
  statement = Burl::Serve::SignedRequest.statement("GET", "/roots", Burl::Serve::SignedRequest::EMPTY_BODY,
    host.host_key.fingerprint, nonce)
  headers = Burl::Serve::SignedRequest.headers(phone.fingerprint, agent.store.signer(phone).sign(statement), nonce)
  HTTP::Client.get("#{host.base_url}/roots", headers: headers).status_code
end

describe "a link home signed in one notebook" do
  it "does not admit the phone in another notebook that is only given its rows" do
    with_link_agent do |agent|
      roots = {"home", "phone"}.map do |name|
        key = agent.keygen("ed25519", "burl_#{name}")
        agent.add(key)
        agent.root(key, name)
      end
      home, phone = roots
      with_test_db do |a|
        with_test_db do |b|
          # Both notebooks know both machines' public keys; only A holds
          # the link, signed by each of them.
          [a, b].each do |db|
            Burl::WriteTransaction.open(db.db) { |conn| roots.each { |root| Burl::Identity.record_root!(conn, root) } }
          end
          Burl::Identity::Link.sign_half!(a.db, agent.store.signer(home), phone.fingerprint)
          Burl::Identity::Link.sign_half!(a.db, agent.store.signer(phone), home.fingerprint)
          Burl::Identity::Link.linked?(a.db, home.fingerprint, phone.fingerprint).should be_true
          Burl::Identity::Link.linked?(b.db, home.fingerprint, phone.fingerprint).should be_false

          host = Burl::Serve::Host.new(b, Burl::Serve::Gate.new, log: nil, pairing: false,
            home_root: -> { home.as(Burl::Identity::Root?) })
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            # The control: B holds no link, so B refuses the phone.
            link_scope_status(host, agent, phone).should eq(401)

            # Carry A's link rows into B, as a drain does.
            rows = a.db.query_all("SELECT signer_fingerprint, signed_fingerprint, signature FROM cross_signatures",
              as: {String, String, Bytes})
            rows.size.should eq(2)
            Burl::WriteTransaction.open(b.db) do |conn|
              rows.each do |(signer, signed, signature)|
                conn.exec("INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) " \
                          "VALUES (?, ?, ?)", args: [signer, signed, signature] of DB::Any)
              end
            end

            # B never answered Accept for this phone, so it still refuses.
            link_scope_status(host, agent, phone).should eq(401)
          ensure
            host.close
          end
        end
      end
    end
  end
end

# Home's half and the phone's half signed into `db`, through the agent, so
# the two are linked there; both machines' roots are recorded first.
private def link_in(db : Burl::Database, agent : IdentitySpecAgent, home : Burl::Identity::Root, phone : Burl::Identity::Root) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    [home, phone].each { |root| Burl::Identity.record_root!(conn, root) }
  end
  Burl::Identity::Link.sign_half!(db.db, agent.store.signer(home), phone.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, agent.store.signer(phone), home.fingerprint)
end

private def link_machines(agent : IdentitySpecAgent) : {Burl::Identity::Root, Burl::Identity::Root}
  home, phone = {"home", "phone"}.map do |name|
    key = agent.keygen("ed25519", "burl_#{name}")
    agent.add(key)
    agent.root(key, name)
  end
  {home, phone}
end

describe "what a link is, once it names a notebook (ADR-0059)" do
  it "is honoured by a copy of the notebook it was made in, which is the same notebook for links" do
    with_link_agent do |agent|
      home, phone = link_machines(agent)
      with_test_db do |a|
        link_in(a, agent, home, phone)
        with_scratch_path do |copy_path|
          a.save
          a.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Identity::Link.notebook_of(copy.db).should eq(Burl::Identity::Link.notebook_of(a.db))
            Burl::Identity::Link.linked?(copy.db, home.fingerprint, phone.fingerprint).should be_true
          ensure
            copy.close
          end
        end
      end
    end
  end

  it "is not answered from a memory of another notebook, even when the rows are identical" do
    with_link_agent do |agent|
      home, phone = link_machines(agent)
      with_test_db do |a|
        with_test_db do |b|
          link_in(a, agent, home, phone)
          Burl::WriteTransaction.open(b.db) do |conn|
            [home, phone].each { |root| Burl::Identity.record_root!(conn, root) }
          end
          # Warm the process-wide memory with A's good rows, then copy every row into B.
          Burl::Identity::Link.linked?(a.db, home.fingerprint, phone.fingerprint).should be_true
          Burl::Identity::Link.linked?(a.db, home.fingerprint, phone.fingerprint).should be_true
          a.db.query_all("SELECT signer_fingerprint, signed_fingerprint, signature FROM cross_signatures",
            as: {String, String, Bytes}).each do |(signer, signed, signature)|
            Burl::WriteTransaction.open(b.db) do |conn|
              conn.exec("INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
                args: [signer, signed, signature] of DB::Any)
            end
          end
          Burl::Identity::Link.linked?(b.db, home.fingerprint, phone.fingerprint).should be_false
          Burl::Identity::Link.state(b.db, home.fingerprint, phone.fingerprint).should eq(Burl::Identity::Link::State::None)
        end
      end
    end
  end

  it "refuses a link signed before it named a notebook, and recognises it as one to make again" do
    with_link_agent do |agent|
      home, phone = link_machines(agent)
      with_test_db do |db|
        Burl::WriteTransaction.open(db.db) do |conn|
          [home, phone].each { |root| Burl::Identity.record_root!(conn, root) }
          { {home, phone}, {phone, home} }.each do |(signer, signed)|
            signature = agent.store.signer(signer).sign(Burl::Identity::Link.legacy_statement(signer.fingerprint, signed.fingerprint))
            conn.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
              args: [signer.fingerprint, signed.fingerprint, signature] of DB::Any)
          end
        end
        # Nothing admits on it ...
        Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_false
        Burl::Identity::Link.state(db.db, home.fingerprint, phone.fingerprint).should eq(Burl::Identity::Link::State::None)
        # ... but it is recognised, so a person can be told to pair again.
        Burl::Identity::Link.legacy_linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
        # The control: a machine that never paired is not legacy either.
        Burl::Identity::Link.legacy_linked?(db.db, home.fingerprint, "SHA256:#{"A" * 43}").should be_false
      end
    end
  end

  it "has home name its notebook to an asker, and tell a v1 half to pair again" do
    with_link_agent do |agent|
      home, phone = link_machines(agent)
      with_test_db do |db|
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(db, gate, log: nil, pairing: true,
          home_root: -> { home.as(Burl::Identity::Root?) })
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code, "Content-Type" => "application/json"}
          named = JSON.parse(HTTP::Client.get("#{host.base_url}/pair", headers: code).body)
          named["notebook"].as_s.should eq(Burl::Identity::Link.notebook_of(db.db))

          body = ->(statement : Bytes) do
            half = agent.store.signer(phone).sign(statement)
            {root: {fingerprint: phone.fingerprint, public_key: Base64.strict_encode(phone.public_key), name: phone.name},
             half: Base64.strict_encode(half)}.to_json
          end
          v1 = HTTP::Client.post("#{host.base_url}/pair", headers: code,
            body: body.call(Burl::Identity::Link.legacy_statement(phone.fingerprint, home.fingerprint)))
          v1.status_code.should eq(400)
          v1.body.should contain("pair again")
          notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
          v2 = HTTP::Client.post("#{host.base_url}/pair", headers: code,
            body: body.call(Burl::Identity::Link.statement(notebook, phone.fingerprint, home.fingerprint)))
          v2.status_code.should eq(202)
        ensure
          host.close
        end
      end
    end
  end
end
