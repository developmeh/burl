# What the stored notebooks of `spec/fixtures/accepts/` are made with and read
# with: two computers, each with a device id, a host key and an owner's key of
# its own, and the fixed texts whose hashes `accepts_survive_upgrades_spec.cr` pins.
#
# The keys below are test keys. Their seeds are written here for anyone to
# read, and no computer uses them for anything else.
module AcceptKeeps
  record Computer, name : String, device : String, seed : Bytes, owner_seed : Bytes do
    # The computer's host key file, as a burl on it would have written it.
    def key_text : String
      Base64.strict_encode(seed) + "\n"
    end

    def pair : Burl::Serve::HostKeyPair
      Burl::Serve::HostKeyPair.from_seed(seed)
    end

    # The owner's key on this computer, which signs what they write.
    def owner : Burl::Identity::DeviceSigner
      key = OpenSSL::PKey::Ed25519.from_raw_private_key(owner_seed)
      raw = key.raw_public_key
      root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
      Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
    end
  end

  A = Computer.new("computer-a", "acce9700000000000000000000000a01", "burl TEST key, computer A only!!".to_slice,
    "burl TEST owner key, computer A!".to_slice)
  B = Computer.new("computer-b", "acce9700000000000000000000000b02", "burl TEST key, computer B only!!".to_slice,
    "burl TEST owner key, computer B!".to_slice)

  # Runs the block as a burl on `computer`: its device id, its owner, and
  # a config folder that holds its host key.
  def self.on(computer : Computer, key : Computer = computer, &)
    dir = File.tempname("accepts")
    Dir.mkdir_p(dir)
    path = File.join(dir, "serve_host_key_ed25519")
    File.write(path, key.key_text, perm: 0o600)
    device, keys, identity = ENV["BURL_DEVICE_ID"]?, Burl::AcceptSignature.keys, Burl::Attribution.identity
    store = Burl::Identity::Store.new(dir)
    store.update! { |config| config.global = computer.owner.root }
    Burl::Attribution.identity = store
    ENV["BURL_DEVICE_ID"] = computer.device
    Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(path)
    begin
      yield
    ensure
      Burl::AcceptSignature.keys = keys
      Burl::Attribution.identity = identity
      device ? (ENV["BURL_DEVICE_ID"] = device) : ENV.delete("BURL_DEVICE_ID")
      FileUtils.rm_rf(dir)
    end
  end

  # The notes of a stored notebook, by title.
  RULES   = "House rules"
  REMOVED = "Old rules"
  LOG     = "Log"
  TIDY    = "Tidy"
  WATER   = "Water"
  TYPED   = "Typed here"
  TODAY   = "Today"

  RULES_LINES   = ["Lanes never push.", "", "Say what was measured \u2014 caf\u00e9 included."]
  REMOVED_LINES = ["This rule was taken back."]
  TIDY_BODY     = "Verb: Tidy {n: note}\n  Doc: Tidies a note.\n  n: The note.\n  Archive n"
  WATER_BODY    = "Recipe: Water\n  Tidy [[Log]]\n  Add text \"done\" to [[Log]]"
  TYPED_BODY    = "Recipe: Typed here\n  Add text \"ran\" to [[Log]]"
  TODAY_LINE    = "water the plants [[Water]] due:2099-01-05 rec:1w"

  # --- What the pins are computed from. Nothing here is an expected value. ---

  PIN_NOTEBOOK = "acce9700000000000000000000000001"
  PIN_SUBJECT  = "acce9700000000000000000000000002"
  PIN_AT       = "2026-12-27T20:00:00.000Z"
  PIN_HASH     = Bytes.new(32) { |i| i.to_u8 }
  PIN_REACH    = %({"acce9700000000000000000000000003":"00ff"})

  # One fixed claim of each kind, with what each puts into its detail.
  def self.claim(kind : Burl::AcceptSignature::Kind) : Burl::AcceptSignature::Claim
    detail = case kind
             in .guidance?        then "7"
             in .recipe?, .typed? then PIN_REACH
             in .line?            then %({"made":"typed"})
             end
    Burl::AcceptSignature::Claim.new(kind, PIN_NOTEBOOK, PIN_SUBJECT, PIN_HASH, detail, A.device, PIN_AT)
  end

  def self.statement(kind : Burl::AcceptSignature::Kind) : Bytes
    Burl::AcceptSignature.statement(claim(kind), A.pair.fingerprint)
  end

  # Three lines of guidance with fixed ids: one plain, one empty, and one that
  # is not ASCII and has rich spans.
  def self.guidance_hash : String
    lines = [
      {"acce9700000000000000000000000011", "Lanes never push.", nil},
      {"acce9700000000000000000000000012", "", nil},
      {"acce9700000000000000000000000013", "caf\u00e9 \u2014 always", %([{"start":0,"length":4,"style":"bold"}])},
    ]
    hashes = lines.map do |id, text, spans|
      Burl::Merkle.block_blob(Burl::Blocks::Block.new(1_i64, 1_i64, "a", text, spans, id)).hash
    end
    Burl::Merkle::Blob.of("guidance", Burl::Merkle.serialize_guidance(hashes.size), hashes).hash
  end

  PIN_RECIPES = {
    "a link and a verb note" => WATER_BODY,
    "a Doc: line that links" => "Recipe: Reads\n  Doc: Reads like [[Log]].\n  Archive [[Log]]",
    "an Example: block"      => "Recipe: Shown\n  Tidy [[Log]]\n\nExample: it tidies the log\n  Run Tidy [[Log]]",
    "a find in every note"   => "Recipe: Finds\n  Find note linking to [[Log]] as pages\n  Add text \"found\" to [[Log]]",
  }

  # Each recipe's hash and reach, in a notebook whose notes have fixed ids.
  def self.fingerprints(db : Burl::Database) : Hash(String, {String, String})
    notes = pin_notes(db)
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
    PIN_RECIPES.transform_values do |body|
      hash, reach = acceptance.fingerprint(body)
      {hash, reach.to_json}
    end
  end

  # The digest of what a dated line asks for.
  def self.line_digest(db : Burl::Database) : String
    notes = pin_notes(db)
    Burl::Recipe::TodoLines.new(notes).parts(TODAY_LINE).not_nil!.digest.hexstring
  end

  private def self.pin_notes(db : Burl::Database) : Burl::Notes
    notes = Burl::Notes.new(db.db)
    return notes unless notes.all.none? { |note| note.title == LOG }
    { {LOG, "", "markdown", "21"}, {TIDY, TIDY_BODY, "recipe", "22"}, {WATER, WATER_BODY, "recipe", "23"} }.each do |title, body, format, tail|
      note = notes.create(nil, title, body: body, format: format)
      db.db.exec("UPDATE notes SET stable_id = ? WHERE id = ?", "acce97000000000000000000000000#{tail}", note.id)
    end
    notes
  end
end
