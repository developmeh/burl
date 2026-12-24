require "./machine"
require "./name"
require "./message"
require "./listing"

module Burl
  module Discovery
    # What a `_burl._tcp` instance says about itself, and what a browser
    # is allowed to believe (RFC 6763 §6, ADR-0034 §8, ticket #397).
    #
    # ## Identity: the answer to #323's foresight question is "no", and it
    # ## is a decision rather than a shrug
    #
    # #323 asks whether the pairing "carry enough identity to answer
    # 'which side is this' before phase 2 needs it". This record carries
    # nothing of the sort, on purpose, and the reason is already in the
    # tree twice:
    #
    #   - **ADR-0034 §2.** Relatedness is `merkle_roots` intersected on
    #     both sides and claimed by neither. Any *claim* a file makes
    #     about its own side is the shape that produced #195, #218, #219
    #     and #224 -- "two byte-identical `.burl` files are the same
    #     file, and `cp` makes two of them". A multicast advertisement is
    #     that claim with the authentication removed and the audience
    #     widened to everybody on the segment.
    #   - **ADR-0034 §8, in as many words.** "Deliberately not in TXT:
    #     any root hash. A root is behind authentication because it lets
    #     its holder test 'did you ever hold this exact tree', and a
    #     multicast announcement is the opposite of behind anything."
    #
    # So the foresight #323 asks for is real and points the other way:
    # **a discovery record carries machine identity and nothing about the
    # file.** (Asked for by the eight characters of its notebook's id, it
    # also answers to them, a hint: §8, amended 2026-12-23. Nothing of
    # them is announced.) The useful thing it can carry is `fp`, the host key
    # fingerprint -- and every property that makes it safe is a property
    # `serve/host_key.cr` already argued for a different reason:
    #
    #   - it is a hash of a secret, not the secret, so multicasting it
    #     gives an attacker nothing `GET /host` would not give a client
    #     with the code;
    #   - it lives in `${XDG_CONFIG_HOME}/burl/serve_host_key`, outside
    #     the `.burl`, so it identifies a **machine** and not a lineage
    #     of files -- which is the exact distinction §2 exists to keep;
    #   - `known_hosts` already pins it, so a browser can label an
    #     instance "the host you fetched from last week" *before* the
    #     TOTP code is typed, and a squatted `_burl._tcp` name is visible
    #     at browse time rather than at fetch time.
    #
    # And the limit, which matters more than the feature: **`fp` is a
    # hint and never a credential.** Trust is still decided by the bytes
    # of `GET /host` behind the gate, checked against `known_hosts`.
    # Anybody can put anybody's fingerprint in a TXT record; what they
    # cannot do is answer `X-Burl-Host-Proof` for it. A browser that
    # skipped the pin because the advert already "matched" would have
    # converted a hint into the credential, which is why nothing in this
    # tree reads `known_hosts` at all.
    #
    # One cost, stated rather than left to be found: a stable fingerprint
    # shouted on every network a laptop joins is a **stable tracking
    # identifier**. That is inside the trusted-LAN premise and outside a
    # coffee shop's, so `fp` is opt-in at the responder rather than
    # always present, and a browser treats its absence as ordinary.
    #
    # ## Everything here is hostile input
    #
    # This is the half of discovery that needs no network to test and the
    # half where the bugs are. Three that are modelled here because a
    # browser prints its results to a terminal:
    #
    #   - **A display name is not a string, it is bytes somebody chose.**
    #     `name=\e[2J\e[H` in a TXT record clears the screen of whoever
    #     browses. Control bytes are a refusal, not an escape, because a
    #     legitimate instance never has one and there is nothing to
    #     recover.
    #   - **A label may contain a dot** (`name.cr`), so a browser
    #     comparing service types with `String#ends_with?` accepts
    #     `evil._burl._tcp.local` as a `_burl._tcp` service. Comparison
    #     is `Name.child_of?`, label by label.
    #   - **A version this build does not know is a refusal.** `v=2`
    #     means somebody is speaking a grammar this code has not read,
    #     and parsing the parts it recognises is exactly ADR-0039's
    #     "guess, and render something plausible, wrong and silent".
    class Advert
      # ADR-0034 §8's reservation, unchanged.
      TXT_VERSION = "1"

      KEY_VERSION     = "v"
      KEY_NAME        = "name"
      KEY_FINGERPRINT = "fp"
      # The fingerprint of the key pair the host serves with, beside `fp`
      # (plan 2622, HK6d). A reader takes fields by name, so a burl that
      # does not know this one reads `fp` and nothing changes for it.
      KEY_NEW_FINGERPRINT = "fp2"
      KEY_PATH            = "path"
      # Present, as `pair=person`, only while the burl shows a code to add a
      # person (plan 411, PAIR-PERSON, frame trust-p3-type-code mark 1):
      # the picker marks that row "code on" and lets only it be picked.
      KEY_PAIR    = "pair"
      PAIR_PERSON = "person"

      # RFC 6763 §6.4 recommends 9 characters or fewer for a key and
      # ~200 bytes for the whole record. The cap here is on what is
      # *read*, and it is a refusal because a 1400-byte TXT record from
      # a `_burl._tcp` instance is not a burl.
      MAX_TXT_BYTES = 400

      # A display name goes on somebody's screen next to a code they are
      # about to type. Long enough for "Paul's MacBook", short enough
      # that it cannot push the code off the line.
      MAX_NAME_BYTES = 63

      # `SHA256:` and 43 unpadded base64 characters -- `HostKey`'s
      # spelling, which is OpenSSH's.
      FINGERPRINT = /\ASHA256:[A-Za-z0-9+\/]{43}\z/

      # `v2:` and 43 unpadded base64 characters: `HostKeyPair`'s spelling.
      NEW_FINGERPRINT = /\Av2:[A-Za-z0-9+\/]{43}\z/

      # A mount with its closing slash: lowercase labels, nothing that
      # could climb out of the port (`..`) or name another host (`//`).
      PATH = /\A(\/[a-z0-9][a-z0-9-]*)+\/\z/

      getter instance : String
      getter host : String
      getter port : UInt16
      getter addresses : Array(String)
      getter display_name : String
      getter fingerprint : String?
      # The fingerprint of the host's key pair, `v2:...`, or nil from a
      # host that announces none.
      getter new_fingerprint : String?
      # Where on the port this notebook answers, such as `/n/recipes/`,
      # for a notebook a router serves (plan 1629, ROUTER-6); nil for a
      # `serve`, which owns the whole port.
      getter path : String?
      # Whether this burl is showing a code to add a person right now.
      getter? pairing : Bool
      # The PTR record's TTL. Zero only in a goodbye (RFC 6762 §10.1).
      getter ttl : UInt32
      # The first eight of the served notebook's id, answered for when asked
      # (`#hint_records`). It is in no record `#records` makes, so no
      # announcement, goodbye or plain answer carries it.
      getter hint : String?

      def initialize(@instance : String, @host : String, @port : UInt16,
                     @addresses : Array(String) = [] of String,
                     display_name : String? = nil,
                     @fingerprint : String? = nil,
                     @path : String? = nil,
                     @ttl : UInt32 = Responder::TTL,
                     @pairing : Bool = false,
                     @new_fingerprint : String? = nil,
                     @hint : String? = nil)
        @display_name = self.class.shown_name(self.class.legible!(display_name || @instance), @instance)
        raise Refused.new("an advert has no port") if @port.zero?
        if path = @path
          raise Refused.new("#{path.inspect} is not a path a notebook answers under, such as /n/recipes/") unless path.matches?(PATH)
        end
        if fp = @fingerprint
          raise Refused.new("#{fp.inspect} is not a SHA256 fingerprint") unless fp.matches?(FINGERPRINT)
        end
        if fp2 = @new_fingerprint
          raise Refused.new("#{fp2.inspect} is not a v2 fingerprint") unless fp2.matches?(NEW_FINGERPRINT)
        end
      end

      # `<instance>._burl._tcp.local`, escaped, which is the only name
      # any of the four records is keyed on.
      def service_instance : String
        "#{Name.escape(@instance)}.#{Discovery.service_name}"
      end

      def base_url : String
        # An address if there is one, because `<host>.local` needs an
        # mDNS resolver the client may not have -- the whole point of the
        # A record riding along in the additional section.
        "http://#{@addresses.first? || @host}:#{@port}#{@path}"
      end

      def withdrawn? : Bool
        @ttl.zero?
      end

      # The same advert at another address: what a responder announces on
      # each interface, which names that interface's own address (RFC 6762
      # §15).
      def at(address : String) : Advert
        Advert.new(@instance, @host, @port, [address], @display_name, @fingerprint, @path, @ttl, @pairing, @new_fingerprint, @hint)
      end

      # The same advert, showing a code to add a person or not.
      def with_pairing(on : Bool) : Advert
        Advert.new(@instance, @host, @port, @addresses, @display_name, @fingerprint, @path, @ttl, on, @new_fingerprint, @hint)
      end

      # What a served notebook publishes. The instance is
      # `<notebook> on <host> (ab12)`, and the suffix is what keeps it
      # unique: two machines left on the NixOS default hostname `nixos`,
      # both serving "notes", would otherwise share one instance name, and
      # a browser keys on that name, so one of them would silently vanish
      # (plan 411 D1b, gap E). The display name leaves the suffix out,
      # because the list draws it from the fingerprint (frame 04).
      def self.serving(notebook : String, hostname : String, fingerprint : String,
                       port : UInt16, address : String, path : String? = nil,
                       new_fingerprint : String? = nil, notebook_id : String? = nil) : Advert
        suffix = Listing.suffix(fingerprint)
        raise Refused.new("#{fingerprint.inspect} is not a SHA256 fingerprint") unless suffix && fingerprint.matches?(FINGERPRINT)
        machine = Machine.name(hostname) || raise Refused.new("#{hostname.inspect} has no first label to advertise")
        label = clean("#{notebook} on #{machine}")
        tail = " (#{suffix})"
        new(
          instance: clean(fit(label, Name::MAX_LABEL - tail.bytesize)) + tail,
          host: "#{machine}.#{DOMAIN}",
          port: port,
          addresses: [address],
          display_name: fit(label, MAX_NAME_BYTES),
          fingerprint: fingerprint,
          path: path,
          new_fingerprint: new_fingerprint,
          hint: notebook_id.try { |id| id[0, 8] if id.matches?(/\A[0-9a-f]{8}/) },
        )
      end

      # The longest prefix of `text` that fits in `bytes`, cut on a
      # character so a long notebook name never ends in half of one.
      private def self.fit(text : String, bytes : Int32) : String
        return text if text.bytesize <= bytes
        String.build do |io|
          used = 0
          text.each_char do |char|
            break if used + char.bytesize > bytes
            io << char
            used += char.bytesize
          end
        end
      end

      # The records a responder answers a `_burl._tcp` query with, in the
      # order RFC 6763 §12 puts them: the PTR is the answer, and SRV/TXT
      # /A are the additionals that save the browser three more queries.
      def records(ttl : UInt32 = Responder::TTL, name : String = Discovery.service_name) : {Array(Message::Record_), Array(Message::Record_)}
        answers = [Message.ptr(name, service_instance, ttl)]
        additionals = [
          Message.srv(service_instance, @host, @port, ttl),
          Message.txt(service_instance, txt_strings, ttl),
        ]
        @addresses.each { |address| additionals << Message.a(@host, address, ttl) }
        {answers, additionals}
      end

      # The answer to a question under this advert's own subtype: the same
      # records, their PTR under that name. Only for an advert with a `hint`.
      def hint_records(ttl : UInt32 = Responder::TTL) : {Array(Message::Record_), Array(Message::Record_)}
        records(ttl, Discovery.hint_name(hint.not_nil!))
      end

      def txt_strings : Array(Bytes)
        out = [
          "#{KEY_VERSION}=#{TXT_VERSION}".to_slice,
          "#{KEY_NAME}=#{@display_name}".to_slice,
        ]
        if fp = @fingerprint
          out << "#{KEY_FINGERPRINT}=#{fp}".to_slice
        end
        if fp2 = @new_fingerprint
          out << "#{KEY_NEW_FINGERPRINT}=#{fp2}".to_slice
        end
        if path = @path
          out << "#{KEY_PATH}=#{path}".to_slice
        end
        out << "#{KEY_PAIR}=#{PAIR_PERSON}".to_slice if @pairing
        out
      end

      # What a browser makes of a response. `Refused` for anything it
      # cannot make an advert out of, `nil` for a packet that simply is
      # not about `_burl._tcp` -- two different answers, because the
      # first is a thing to count and the second is every other packet on
      # the group.
      # With `hint`, only an answer under that subtype is read.
      def self.from_packet?(packet : Message::Packet, hint : String? = nil) : Advert?
        return nil unless packet.response?
        asked = hint ? Discovery.hint_name(hint) : Discovery.service_name

        ptr = packet.records.find do |rr|
          rr.type == Message::TYPE_PTR && Name.equal?(rr.name, asked)
        end
        return nil unless ptr

        instance_name = ptr.target
        raise Refused.new("a PTR for #{Discovery.service_name} names nothing") unless instance_name
        # Label by label. `String#ends_with?` here is how
        # `evil._burl._tcp.local` becomes a burl host.
        unless Name.child_of?(instance_name, Discovery.service_name)
          raise Refused.new("#{instance_name.inspect} is not an instance of #{Discovery.service_name}")
        end

        srv = packet.records.find { |rr| rr.type == Message::TYPE_SRV && Name.equal?(rr.name, instance_name) }
        raise Refused.new("#{instance_name.inspect} was announced with no SRV") unless srv
        target = srv.target
        port = srv.port
        raise Refused.new("an SRV for #{instance_name.inspect} carries no target or port") unless target && port

        txt = packet.records.find { |rr| rr.type == Message::TYPE_TXT && Name.equal?(rr.name, instance_name) }
        pairs = txt ? decode_txt(txt.strings || [] of Bytes) : {} of String => String?

        version = pairs[KEY_VERSION]?
        raise Refused.new("#{instance_name.inspect} announced no #{KEY_VERSION}=") unless version
        unless version == TXT_VERSION
          raise Refused.new("#{instance_name.inspect} speaks #{KEY_VERSION}=#{version.inspect}, and this build reads #{TXT_VERSION}")
        end

        addresses = packet.records.compact_map do |rr|
          rr.address if rr.type == Message::TYPE_A && Name.equal?(rr.name, target)
        end

        new(
          instance: Name.labels(instance_name).first,
          host: target,
          port: port,
          addresses: addresses,
          display_name: pairs[KEY_NAME]?,
          fingerprint: pairs[KEY_FINGERPRINT]?,
          path: pairs[KEY_PATH]?,
          ttl: ptr.ttl,
          pairing: pairs[KEY_PAIR]? == PAIR_PERSON,
          new_fingerprint: pairs[KEY_NEW_FINGERPRINT]?,
        )
      end

      # RFC 6763 §6.4, and the three rules in it that a naive `split("=")`
      # gets wrong: the **first** occurrence of a key wins (a later one
      # is not an update, it is ignored), a string with no `=` is a
      # boolean attribute rather than an empty value, and a zero-length
      # string is ignored entirely rather than being a key of `""`.
      def self.decode_txt(strings : Array(Bytes)) : Hash(String, String?)
        total = strings.sum { |string| string.size + 1 }
        raise Refused.new("a TXT record of #{total} bytes is past the #{MAX_TXT_BYTES} this reads") if total > MAX_TXT_BYTES

        out = {} of String => String?
        strings.each do |string|
          next if string.empty?
          index = string.index('='.ord.to_u8)
          # A leading `=` is a string with no key at all. RFC 6763
          # §6.4's word is "ignore", and a parser that took the empty
          # string as a key would be inventing one.
          next if index == 0

          key = String.new(index ? string[0, index] : string).downcase
          next unless key.each_char.all? { |c| c.ord >= 0x20 && c.ord <= 0x7E && c != '=' }
          next if out.has_key?(key)

          out[key] = index ? legible!(String.new(string[index + 1..])) : nil
        end
        out
      end

      # What a name cannot show: format characters but the two joiners, the
      # line and paragraph separators, and U+FFFD. The three subdivision
      # flags keep their tag characters. Found.kt has the same rule.
      UNSHOWN = /(\x{1F3F4}\x{E0067}\x{E0062}(?:\x{E0065}\x{E006E}\x{E0067}|\x{E0073}\x{E0063}\x{E0074}|\x{E0077}\x{E006C}\x{E0073})\x{E007F})|[\x{2028}\x{2029}\x{FFFD}]|(?![\x{200C}\x{200D}])\p{Cf}/

      def self.clean(name : String) : String
        name.scrub.gsub(UNSHOWN) do |found, match|
          next found if match[1]?
          found.in?("\u2028", "\u2029") ? " " : ""
        end.strip
      end

      # The name a row shows: the stated one, else the service's own.
      def self.shown_name(stated : String, service : String = "") : String
        clean(stated).presence || clean(service.scrub.delete { |c| refused?(c) }).presence || "(no name)"
      end

      # A real control character, or what stands for a lost byte. Not
      # `Char#control?`, which also takes in every format character.
      private def self.refused?(char : Char) : Bool
        char.ord < 0x20 || 0x7F <= char.ord <= 0x9F || char == '\uFFFD'
      end

      # A value that is going to be printed. Bytes off a multicast group
      # are not a string until something says so, and this is that
      # something: valid UTF-8 with nothing lost, no control characters, bounded.
      #
      # A refusal rather than a sanitisation, because there is no honest
      # reading of `name=\e[2J` -- the sender either meant to clear
      # somebody's terminal or is not a burl. Both are answered by
      # dropping the advertisement.
      def self.legible!(value : String) : String
        raise Refused.new("a TXT value is not valid UTF-8") unless value.valid_encoding?
        raise Refused.new("a TXT value is #{value.bytesize} bytes, past #{MAX_NAME_BYTES}") if value.bytesize > MAX_NAME_BYTES
        value.each_char do |char|
          if refused?(char)
            raise Refused.new("a TXT value carries a control character or a lost byte (U+#{char.ord.to_s(16).rjust(4, '0').upcase})")
          end
        end
        value
      end
    end
  end
end
