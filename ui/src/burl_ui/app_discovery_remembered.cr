require "burl-backend/burl/discovery/listing"
require "./app"

module Burl
  module UI
    # What the Serve panel's list says of a computer this notebook syncs
    # with (plan 411, SLICE SERVELAST).
    @[Part("window")]
    class App
      # The computers listed before anything answers: the Serve panel's
      # alone. Type their code lists what is on the network.
      def disc_remembered : Array(Burl::Serve::SyncRecord::Entry)
        @mode == Mode::Serve ? linked_sync_computers : [] of Burl::Serve::SyncRecord::Entry
      end

      # When a remembered computer last finished a signed sync, or was
      # paired if none has. `PairedComputer#synced?` decides which, as it
      # does for the row's tag. Nil where the record has no such time.
      private def disc_when(r : Burl::Discovery::Listing::Row, now : Time) : String?
        computer = paired_computer(r.base_url) || return nil
        done = computer.entry.signed if computer.synced? # rule:rowsynced
        return App.disc_dated("synced", done.at, now) if done
        computer.entry.paired_at.try { |at| App.disc_dated("paired", at, now) }
      end

      # "synced today 14:32", else "synced Dec 19", with the year when it
      # is not this one, on this machine's clock. `word` comes first.
      def self.disc_dated(word : String, at : Time, now : Time, location : Time::Location = Time::Location.local) : String
        local, today = at.in(location), now.in(location)
        return "#{word} today #{local.to_s("%H:%M")}" if local.date == today.date
        "#{word} #{local.to_s(local.year == today.year ? "%b %-d" : "%b %-d %Y")}"
      end

      # "address:port", with the path for a remembered computer, whose
      # click fills it; a recorded `https://` address is shown whole.
      private def disc_place(r : Burl::Discovery::Listing::Row) : String
        return "#{r.address}:#{r.port}" unless r.synced_at
        if url = r.url
          return url.lchop("http://").chomp('/')
        end
        "#{r.address}:#{r.port}#{r.path.chomp('/')}"
      end
    end
  end
end
