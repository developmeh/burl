require "burl-backend/burl/discovery/listing"
require "./app"

module Burl
  module UI
    # The listings the render scenarios draw, one per state D1a Revision 1
    # draws (plan 411, frames 03a-08). Names, addresses and fingerprints
    # are the frames' own made-up ones. Every snapshot is taken at the same
    # pinned moment, so "looked 3 s ago" and "2 days ago" read the same on
    # every run.
    module DiscFixtures
      alias L = Burl::Discovery::Listing

      AT = Time.utc(2026, 10, 16, 14, 32, 0)

      private def self.fp(prefix : String) : String
        "SHA256:#{prefix}#{"x" * 39}"
      end

      MAC  = L::Row.new("burl on pauls-mbp", "pauls-mbp", "192.168.1.23", 7373_u16, L::Sources::Lan, fp("Qm9u"), last_answered: AT)
      AB12 = L::Row.new("notes on nixos", "nixos", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("ab12"), last_answered: AT)
      C7E0 = L::Row.new("notes on nixos", "nixos", "192.168.1.57", 7373_u16, L::Sources::Lan, fp("c7E0"), last_answered: AT)

      def self.snapshot(name : String) : L::Snapshot?
        looked = AT - 3.seconds
        case name
        when "looking-empty"
          L::Snapshot.new(L::State::Looking, look_progress: 0.5 / 3, taken_at: AT)
        when "looking-one"
          L::Snapshot.new(L::State::Looking, [MAC], look_progress: 2.0 / 3, taken_at: AT)
        when "filtered"
          L::Snapshot.new(L::State::Filtered, recent_tried: 2, looked_at: looked, taken_at: AT)
        when "no-route"
          L::Snapshot.new(L::State::NoRoute, recent_tried: 2, looked_at: looked, taken_at: AT)
        when "nothing"
          L::Snapshot.new(L::State::Nothing, recent_tried: 2, looked_at: looked, taken_at: AT)
        when "filtered-none-tried"
          L::Snapshot.new(L::State::Filtered, looked_at: looked, taken_at: AT)
        when "nothing-none-tried"
          L::Snapshot.new(L::State::Nothing, looked_at: looked, taken_at: AT)
        when "lan"
          L::Snapshot.new(L::State::Listed, [MAC, AB12, C7E0], looked_at: looked, taken_at: AT)
        when "lan-roots"
          # ID1-LINK: pauls-mbp advertises the root lenovo is linked with,
          # nixos (ab12) a root linked with nothing, and c7E0 no root, as an
          # older burl sends. The roots are the real keys, and both halves
          # are real, in seed/disc-lan-claimed-root.sql: every row still
          # reads "unverified", because an advert proves nothing.
          L::Snapshot.new(L::State::Listed, [
            L::Row.new("burl on pauls-mbp", "pauls-mbp", "192.168.1.23", 7373_u16, L::Sources::Lan, fp("Qm9u"),
              last_answered: AT, root: "SHA256:2JMeiHwRFFCt/CxeIsML1mxGtkzyqPSWWad3YQ08qwo"),
            L::Row.new("notes on nixos", "nixos", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("ab12"),
              last_answered: AT, root: "SHA256:qf2MuDQZ9ZAUenySpd7qtqFCLtSNnfn7XVgsh5e6Wb4"),
            C7E0,
          ], looked_at: looked, taken_at: AT)
        when "recent"
          L::Snapshot.new(L::State::NoRoute, [
            L::Row.new("burl on pauls-mbp", "pauls-mbp", "192.168.1.23", 7373_u16, L::Sources::Recent, fp("Qm9u"),
              last_answered: AT, name_recorded_at: AT - 2.days),
            L::Row.new("notes on studio-pi", "studio-pi", "10.0.4.12", 7374_u16, L::Sources::Recent, fp("Zx3k"),
              last_answered: AT, name_recorded_at: Time.utc(2026, 10, 9, 9, 0, 0)),
          ], recent_tried: 2, looked_at: looked, taken_at: AT)
        when "filtered-listed"
          # The longest header the panel draws: the longest prefix, a
          # two-digit count (a look that ended this second reads 15 s).
          L::Snapshot.new(L::State::Filtered, [MAC, AB12], recent_tried: 2, looked_at: AT, taken_at: AT)
        when "quiet"
          quiet = L::Row.new("notes on nixos", "nixos", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("ab12"),
            last_answered: AT - 1.minute, misses: L::MISSES_BEFORE_QUIET)
          L::Snapshot.new(L::State::Listed, [MAC, quiet, C7E0], looked_at: AT - 2.seconds, taken_at: AT)
        when "reasking"
          L::Snapshot.new(L::State::Listed, [MAC, AB12, C7E0], look_progress: 0.4, looked_at: AT - 15.seconds, taken_at: AT)
        end
      end
    end

    class App
      # The list's script steps. True when `step` was one of them.
      #
      # "disc:<fixture>" replaces the open panel's listing with one of
      # `DiscFixtures`' snapshots; "disc-click:<row>" is a click on a row
      # and "disc-hover:<row>" pins the hover a pointer would make;
      # "disc-hover:none" pins that no row is hovered, wherever the
      # harness's pointer rests (BUG DISCHOVER).
      # "pull-pin-fetching:<bytes>:<total>" puts the pull into its
      # fetching stage at that count with no transfer behind it, which no
      # scenario could otherwise reach without a host (frame 07).
      # "send-pin-<state>" does the same for Send's states (`#run_send_pin`).
      private def run_disc_step(step : String) : Bool
        if step.starts_with?("disc:")
          snap = DiscFixtures.snapshot(step[5..]) || raise "no discovery fixture #{step[5..].inspect}"
          use_discovery_source!(Burl::Discovery::FakeListing.new(snap))
        elsif step.starts_with?("disc-click:")
          disc_choose!(step[11..].to_i)
        elsif step == "disc-hover:none"
          pin_disc_hover_off!
        elsif step.starts_with?("disc-hover:")
          pin_disc_hover!(step[11..].to_i)
        elsif step.starts_with?("pull-pin-fetching:")
          bytes, _, total = step[18..].partition(':')
          pin_pull_fetching!(bytes.to_i64, total.empty? ? nil : total.to_i64)
        elsif step.starts_with?("send-pin-")
          run_send_pin(step[9..])
        else
          return false
        end
        true
      end
    end
  end
end
