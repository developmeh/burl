require "./note_ref"

module Burl
  module UI
    # What a `burl://` URL asks burl to do (#520).
    #
    # Its own raylib-free module for `note_ref.cr`'s reason: the grammar
    # is specced without a window, and this one is reached from `ui.cr`
    # before any window exists at all.
    #
    # ## Two verbs, and the split between them is the decision
    #
    # `NoteRef` owns the spelling of **one** verb -- `burl://note/<id>`,
    # an address *inside* a database. This module owns the question one
    # level up: which verb is this, and is it one we have.
    #
    #     burl://note/<32-hex|digits>[#<line>]   an address in the open file
    #     burl://open/<local path>               a file to open
    #     burl://import/<host>[:<port>]/<token>  a notebook to fetch in
    #
    # **`open` and `import` are two functions, not one with a mode.**
    # Paul's words on #520: *"burl open paths can be local only and
    # import is something else. So you are colluding burl open with burl
    # import 2 functions."*
    #
    # **Local is what `open` IS, not a restriction placed on it.** There
    # is no remote variant to guard against: a remote `.burl` cannot be
    # had without an authenticated session, and that gate is deliberate
    # -- *"I would not be able to blind download a burl without authing
    # first which is intentional."* So the `://` refusal below is a
    # statement about **spelling** (a URL is not a path) rather than a
    # security measure standing between a caller and a fetch. There is
    # nothing on the other side of it.
    #
    # Which is why `import/` takes a **source** and not a path, and why
    # neither verb grows a parameter the other could reuse. The precedent
    # this file sets, deliberately: three verbs, different shapes, no
    # shared argument.
    #
    # ## The surface, since any page can emit one of these
    #
    # A forged `burl://open/...` link can ask you to open **a burl file
    # you already have on this machine**. That is the whole of it, and
    # Paul weighed it and declined a gate: *"I guess someone could
    # fabricate this but now I am wondering what the value would be."*
    # No confirmation dialog, no directory allowlist.
    #
    # Two conditions still hold, and they are about being *correct*
    # rather than about being safe. Both are the caller's in `ui.cr`,
    # because both are questions about the filesystem:
    #
    #   * **it must already exist** -- `open/` never creates, so a wrong
    #     path is a visible refusal and not a new empty database;
    #   * **it must already be a burl database**, decided by
    #     `Burl::Database.database_file?`, which *reads* sixteen bytes.
    #     Deciding by opening would mean a mistyped path becomes a file
    #     burl has written to.
    #
    # ## `import`'s surface is a different question, not the same one
    #
    # The paragraph above says `open`'s `://` refusal is a **spelling**
    # rule rather than a gate, and gives the reason: *there is nothing on
    # the other side of it*. `import` is the verb where there **is**
    # something on the other side, so its refusals are not that paragraph
    # copied -- they are its counterpart, and they answer a different
    # question.
    #
    # **What makes a remote source legitimate here:** the fetch it names
    # is authenticated. A source without a live serve, a spent token or a
    # session the host does not recognise yields nothing, which is the
    # same gate `open`'s paragraph says is deliberate -- *"I would not be
    # able to blind download a burl without authing first which is
    # intentional."* A forged `burl://import/...` link therefore asks the
    # person to accept a dialog for a fetch that will fail, rather than
    # asking burl to pull a stranger's notebook.
    #
    # **What is still not legitimate, and is refused here:** a source
    # naming **this machine**. Paul's third ruling on #520. There is no
    # case where importing a notebook into itself is wanted, and
    # `is_copy` names a **side rather than a file** -- the root of four
    # past reintegration bugs -- so a handoff is exactly where two
    # machines can each believe they are home.
    #
    # **Only the self-evident spellings are refused here, and that split
    # is deliberate.** `localhost`, `127.0.0.1`, `::1` and `0.0.0.0` name
    # this machine in the URL itself, which is a fact about the string.
    # Whether `studio.local` or `192.168.1.40` is *this* box is a fact
    # about the machine, and belongs to the caller for the same reason
    # the filesystem conditions above do: **this module says what the URL
    # asks for, never whether the answer is available.** The caller owes
    # that check and `ui.cr` is where it goes; a parser that resolved
    # hostnames would be a parser whose spec needs a network.
    #
    # **And the source is carried opaquely on purpose.** Host, port and
    # token, and no scheme -- because the transport is not decided.
    # #406's TLS is deferred rather than refused (Paul, 2026-09-14:
    # *"we skip tls we can do this without tls for now its still all
    # over my home lan"*), so whether this address is reached over http
    # or https is the fetch layer's answer to give later. **`port` is
    # `nil` when the URL omits it rather than defaulting to
    # `Serve::Host::DEFAULT_PORT`**, for the same reason: a default is an
    # answer, and this module does not have one to give. Nothing here
    # should have to change when the channel lands.
    #
    # This module's own job stops where the filesystem starts: it says
    # what the URL *asks for*, never whether the answer is available.
    module BurlUrl
      SCHEME = "burl://"

      # The verbs this build knows. An unknown verb parses to `nil` --
      # the same position `NoteRef.parse` takes about an unknown
      # spelling, and for the same reason: a link written against a
      # future verb should fail visibly rather than being bent into the
      # nearest one we do have.
      NOTE_VERB   = "note/"
      OPEN_VERB   = "open/"
      IMPORT_VERB = "import/"

      # `burl://open/<path>`: open this database.
      #
      # The path is carried verbatim. Percent-decoding happens here
      # because a URL is where a space becomes `%20`, and a person's
      # `~/My Notes/work.burl` is a perfectly ordinary path that cannot
      # survive a URL otherwise.
      record OpenDatabase, path : String

      # `burl://note/<id>`: an address inside whichever database is
      # open. Carries `NoteRef`'s own parsed target rather than
      # re-spelling it, so there is one authority on that grammar.
      record OpenNote, target : NoteRef::Target

      # `burl://import/<host>[:<port>]/<token>`: a notebook to fetch in
      # from another machine (#520).
      #
      # **Opaque on purpose.** Host, port and token are what the URL
      # says; there is no scheme here because the transport is not
      # decided, and `port` is `nil` rather than a default because a
      # default would be this module answering a question it does not
      # own. See the `import` section above.
      #
      # A `record` rather than a `URI`: a `URI` carries a scheme, and
      # the moment this held one it would be claiming something about
      # the channel.
      record ImportSource, host : String, port : Int32?, token : String

      alias Request = OpenDatabase | OpenNote | ImportSource

      # `nil` for anything that is not ours, exactly as
      # `NoteRef.parse`. A caller hands this any argument it was given
      # and asks "is this a burl URL, and which".
      def self.parse(url : String) : Request?
        return nil unless url.starts_with?(SCHEME)
        rest = url[SCHEME.size..]

        if rest.starts_with?(OPEN_VERB)
          path = decode(rest[OPEN_VERB.size..])
          return nil if path.nil? || path.empty?
          # A path, not a URL -- a spelling rule, not a gate. Nothing
          # here would fetch `burl://open/https://host/x.burl` if it
          # were allowed through; it would be treated as a relative
          # path named `https:` and refused one layer down as not a
          # file. Refusing it *here* is the difference between "burl
          # cannot find https:/host/x.burl" and saying what is actually
          # wrong: `open` takes a path and this is a URL.
          return nil if path.includes?("://")
          OpenDatabase.new(path)
        elsif rest.starts_with?(IMPORT_VERB)
          parse_import(rest[IMPORT_VERB.size..])
        elsif rest.starts_with?(NOTE_VERB)
          # Handed back whole, because `NoteRef` owns this spelling and
          # a second parser for it is a second thing to keep in step.
          (target = NoteRef.parse(url)) ? OpenNote.new(target) : nil
        end
      end

      # Spellings that name this machine in the URL itself. Refused
      # here because they are a fact about the string; anything else
      # that happens to be this box is the caller's to notice, and the
      # `import` section above says why that line is drawn there.
      SELF_HOSTS = {"localhost", "127.0.0.1", "::1", "0.0.0.0", "[::1]", "[::]"}

      # `<host>[:<port>]/<token>`, with the token carried verbatim and
      # the host lower-cased, since a hostname is case-insensitive and
      # two spellings of one machine should not read as two sources.
      #
      # Everything here is a refusal about the **URL**. Whether the
      # serve is up, the token spent or the host reachable are all
      # questions for later and none of them is asked.
      private def self.parse_import(rest : String) : ImportSource?
        source = import_parts(rest)
        return nil if source.nil? || SELF_HOSTS.includes?(source.host)
        source
      end

      # The import grammar with every refusal but the self-host one.
      private def self.import_parts(rest : String) : ImportSource?
        authority, slash, token = rest.partition('/')
        return nil if slash.empty?
        token = decode(token)
        # One segment, by the grammar above -- `.../<token>/more` is
        # not a longer token, it is a URL written against some other
        # verb's shape.
        return nil if token.nil? || token.empty? || token.includes?('/')

        return nil unless split = split_authority(authority)
        host, port = split
        host = decode(host).try(&.downcase)
        return nil if host.nil? || host.empty?
        ImportSource.new(host, port, token)
      end

      # A well-formed import link, whether or not it names this machine
      # (#520 S2).
      #
      # `.parse` answers nil both for a link naming `localhost` and for
      # one that is not a burl link at all, which is right for a parser
      # and not enough for the caller that has to TELL the person which:
      # "names this machine" and "cannot be read" are different
      # sentences, and printing one for the other is a false reason half
      # the time. So the caller asks this, and `.self_import?`.
      def self.import_source(url : String) : ImportSource?
        prefix = SCHEME + IMPORT_VERB
        return nil unless url.starts_with?(prefix)
        import_parts(url[prefix.size..])
      end

      # Whether `url` is a well-formed import link whose host is one of
      # `SELF_HOSTS` -- the half of Paul's ruling 3 the URL alone can
      # answer. The other half, a LAN name for this machine, is
      # `LocalAddress.this_machine?`, asked by the receiving burl.
      def self.self_import?(url : String) : Bool
        import_source(url).try { |source| SELF_HOSTS.includes?(source.host) } || false
      end

      # `<host>` or `<host>:<port>`, into the two of them.
      #
      # **The colon is not a separator until you know it is one.** An
      # IPv6 literal is made of colons, so `::1` is a whole host and
      # `[::1]:7373` is a host and a port -- and reading the last colon
      # of `::1` as a separator yields the host `::` on port 1, which
      # is a *different machine* that happens to parse. That is how the
      # `::1` entry in `SELF_HOSTS` would have gone unreachable while
      # reading as though it were covering the case.
      private def self.split_authority(authority : String) : {String, Int32?}?
        if authority.starts_with?('[')
          return {authority, nil} unless close = authority.index("]:")
          host, port_text = authority[0, close + 1], authority[(close + 2)..]
        elsif authority.count(':') == 1
          host, _, port_text = authority.partition(':')
        else
          # No colon, or several and unbracketed: a name, an IPv4
          # address, or a bare IPv6 literal. None of them carries a
          # port.
          return {authority, nil}
        end

        port = port_text.to_i?
        return nil unless port && 0 < port <= 65_535
        {host, port}
      end

      FILE_SCHEME = "file://"

      # A `file://` URL back into the path it names; anything else
      # unchanged.
      #
      # **This is the other half of registering the scheme, not a
      # nicety.** A desktop entry that handles `x-scheme-handler/burl`
      # must use `%u`, and `%u` is what a file manager fills with
      # `file:///home/...` for an ordinary double-click where `%f`
      # would have given a plain path. Without this, adding the scheme
      # to the entry that already carried `MimeType=` would have broken
      # the file-type association v1.46.1 landed.
      #
      # A host part is dropped when it is empty or `localhost`, which
      # is the only shape a local file manager produces, and refused
      # otherwise -- `file://otherbox/x.burl` names a file on another
      # machine and burl has no way to open that. So is one whose path
      # `.decode` answers nil for.
      def self.strip_file_scheme(argument : String) : String
        return argument unless argument.starts_with?(FILE_SCHEME)
        rest = argument[FILE_SCHEME.size..]
        # `file:///path` -- empty host, the usual form.
        return decode(rest) || argument if rest.starts_with?('/')
        host, slash, tail = rest.partition('/')
        return argument if slash.empty?
        host == "localhost" ? decode("/#{tail}") || argument : argument
      end

      # Minimal percent-decoding: `%NN` and nothing else.
      #
      # Not `URI.decode`, and that is deliberate rather than
      # not-invented-here. `URI.decode` also turns `+` into a space,
      # which is a form-encoding rule and not a path rule -- and a file
      # called `c++ notes.burl` is a real thing somebody has. A path
      # that arrives here has exactly one transformation applied to it
      # on the way out, so a round trip is something a spec can state.
      #
      # Nil when a zero byte comes out: no path, host or token holds one,
      # and `File.exists?` raises on it.
      private def self.decode(raw : String) : String?
        text = String.build do |io|
          i = 0
          while i < raw.bytesize
            if raw.byte_at(i) == '%'.ord && i + 2 < raw.bytesize &&
               (hex = raw[i + 1, 2].to_u8?(16))
              io.write_byte(hex)
              i += 3
            else
              io.write_byte(raw.byte_at(i).to_u8)
              i += 1
            end
          end
        end
        text.includes?('\0') ? nil : text
      end
    end
  end
end
