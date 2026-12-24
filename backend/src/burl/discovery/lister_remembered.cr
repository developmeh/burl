require "./listing"

module Burl
  module Discovery
    # The computers a notebook syncs with, as the live listing holds them
    # (plan 411, SLICE SERVELAST): listed before anything answers, joined
    # by an announcement that carries one of their keys, and never dropped
    # while the listing lives.
    class Lister < Listing::Source
      # A computer this notebook syncs with (plan 411, SLICE SERVELAST):
      # listed before anything answers, at the whole address recorded for
      # it. `fingerprint` is the new key pinned for that address, and
      # `keys` every new key its identity key signed for.
      record Remembered, name : String, url : String, synced_at : Time,
        fingerprint : String? = nil, keys : Array(String) = [] of String

      # A remembered computer with its address taken apart.
      private record Known, computer : Remembered, host : String, port : UInt16, path : String, tls : Bool do
        def probe : Recent
          Recent.new(host, port, computer.name, computer.synced_at, path: path, tls: tls)
        end
      end

      # Lists `computer` before anything has answered. Its place in the
      # list is kept for as long as the listing lives.
      private def remember(computer : Remembered) : Nil
        uri = URI.parse(computer.url)
        host = uri.host.presence || return
        tls = uri.scheme == "https"
        port = (uri.port || (tls ? 443 : 80)).to_u16
        path = uri.path.chomp('/')
        known = Known.new(computer, host, port, path, tls)
        key = "#{computer.fingerprint || computer.keys.first? || "#{host}:#{port}"}#{path}"
        return if @known.has_key?(key)
        @known[key] = known
        computer.keys.each { |fingerprint| @key_rows["#{fingerprint}#{path}"] ||= key }
        @origins[key] = Recent.key(host)
        @rows[key] = remembered_row(known, asking: true)
      rescue URI::Error | OverflowError
        # An address that cannot be read lists nothing.
      end

      private def remembered_row(known : Known, *, moved_from : String? = nil,
                                 last_answered : Time? = nil, asking : Bool = false) : Listing::Row
        computer = known.computer
        Listing::Row.new(Advert.shown_name(computer.name, known.host), known.host, known.host, known.port, Listing::Sources::None,
          last_answered: last_answered, path: known.path, moved_from: moved_from,
          new_fingerprint: computer.fingerprint, synced_at: computer.synced_at, asking: asking,
          url: moved_from ? nil : computer.url)
      end

      # A remembered computer's row keeps the name recorded for it, and its
      # recorded address while it is found there.
      private def dress(key : String, row : Listing::Row) : Listing::Row
        known = @known[key]? || return row
        url = row.moved_from.nil? && row.port == known.port ? known.computer.url : nil
        copy(row, name: Advert.shown_name(known.computer.name, known.host), synced_at: known.computer.synced_at, url: url)
      end

      # The key of the row an answer belongs to: a remembered computer's,
      # by the new key and the path, else `#row_key`'s.
      private def listed_key(old : String?, new : String?, fallback : String, path : String) : String
        if new && (key = @key_rows["#{new}#{path.chomp('/')}"]?)
          old.try { |fingerprint| @old_keys["#{fingerprint}#{path}"] = key }
          return key
        end
        row_key(old, new, fallback, path)
      end

      # As `#heard_recent`, for a remembered computer's probe.
      private def heard_remembered(key : String, known : Known, addresses : Array(String)?) : Nil
        origin = Recent.key(known.host)
        @mutex.synchronize do
          @resolved[key] = {origin, addresses} if addresses
          if existing = @rows[key]?
            if same_machine?(key, existing, origin, known.host)
              take(key, origin, copy(existing, last_answered: Time.utc, misses: 0, asking: false))
            else
              claim = remembered_row(known, moved_from: "#{existing.address}:#{existing.port}", last_answered: Time.utc)
              if existing.answering?
                @claims[key] = {origin, claim}
              else
                take(key, origin, claim)
              end
            end
          end
        end
      end
    end
  end
end
