require "burl-backend/burl/discovery/listing"
require "./app"

module Burl
  module UI
    # What the Serve panel's list says of a computer this notebook syncs
    # with (plan 411, SLICE SERVELAST).
    class App
      # The computers listed before anything answers: the Serve panel's
      # alone. Type their code lists what is on the network.
      def disc_remembered : Array(Burl::Serve::SyncRecord::Entry)
        @mode == Mode::Serve ? linked_sync_computers : [] of Burl::Serve::SyncRecord::Entry
      end

      # "synced today 14:32", else "synced Dec 19", with the year when it
      # is not this one, on this machine's clock.
      def self.disc_synced(at : Time, now : Time, location : Time::Location = Time::Location.local) : String
        local, today = at.in(location), now.in(location)
        return "synced today #{local.to_s("%H:%M")}" if local.date == today.date
        "synced #{local.to_s(local.year == today.year ? "%b %-d" : "%b %-d %Y")}"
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
