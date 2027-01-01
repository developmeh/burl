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

      # A new key's fingerprint, for a row whose computer announces one.
      private def self.fp2(prefix : String) : String
        "v2:#{prefix}#{"x" * 39}"
      end

      MAC  = L::Row.new("burl on pauls-mbp", "pauls-mbp", "192.168.1.23", 7373_u16, L::Sources::Lan, fp("Qm9u"), last_answered: AT)
      AB12 = L::Row.new("notes on nixos", "nixos", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("ab12"), last_answered: AT)
      C7E0 = L::Row.new("notes on nixos", "nixos", "192.168.1.57", 7373_u16, L::Sources::Lan, fp("c7E0"), last_answered: AT)

      # The computers the SERVELAST frames draw as synced with, the last
      # synced first.
      STUDIO_URL = "http://192.168.1.44:7374/n/recipes"
      LAPTOP_URL = "http://192.168.1.61:7373"

      # Studio Mac's key, which its row states and a signed sync with it
      # was recorded under.
      STUDIO_KEY = fp2("Kd7s")

      # `finished` is whether a signed sync with Studio Mac has finished,
      # which its row reads "trusted" for, and "sync to finish" without.
      def self.linked(finished : Bool = true) : Array(Burl::Serve::SyncRecord::Entry)
        signed = Burl::Serve::SyncRecord::Transfer.new(STUDIO_KEY, STUDIO_URL, AT) if finished
        laptop_at = Time.utc(2026, 10, 12, 9, 0, 0)
        [
          Burl::Serve::SyncRecord::Entry.new("", STUDIO_KEY, "Studio Mac", STUDIO_URL, AT, signed: signed, paired_at: AT),
          Burl::Serve::SyncRecord::Entry.new("", "v2:laptop", "Old laptop", LAPTOP_URL, laptop_at,
            signed: Burl::Serve::SyncRecord::Transfer.new("v2:laptop", LAPTOP_URL, laptop_at)),
        ]
      end

      # The two remembered rows, each in the state given.
      private def self.remembered(misses : Int32 = 0, asking : Bool = false,
                                  studio_lan : Bool = false) : Array(L::Row)
        studio, laptop = linked
        [
          L::Row.new(studio.name, "192.168.1.44", "192.168.1.44", 7374_u16,
            studio_lan ? L::Sources::Lan : L::Sources::None,
            last_answered: studio_lan ? AT : nil, misses: studio_lan ? 0 : misses,
            path: "/n/recipes", synced_at: studio.used_at, asking: asking, url: studio.url,
            new_fingerprint: studio_lan ? STUDIO_KEY : nil),
          L::Row.new(laptop.name, "192.168.1.61", "192.168.1.61", 7373_u16, L::Sources::None,
            misses: misses, synced_at: laptop.used_at, asking: asking, url: laptop.url),
        ]
      end

      def self.remembered_snapshot(name : String) : L::Snapshot?
        looked = AT - 3.seconds
        case name
        when "remembered-asking"
          L::Snapshot.new(L::State::Looking, remembered(asking: true), look_progress: 0.5 / 3, taken_at: AT)
        when "remembered-answered", "remembered-unfinished"
          kitchen = L::Row.new("kitchen-pi", "kitchen-pi", "192.168.1.90", 7373_u16, L::Sources::Lan, fp("Zx3k"), last_answered: AT)
          rows = remembered(misses: L::MISSES_BEFORE_QUIET, studio_lan: true) << kitchen
          L::Snapshot.new(L::State::Listed, rows, looked_at: looked, taken_at: AT)
        when "remembered-silent"
          L::Snapshot.new(L::State::Listed, remembered(misses: L::MISSES_BEFORE_QUIET), looked_at: looked, taken_at: AT)
        end
      end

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
        when "person"
          # trust-p3-type-code: lenovo showing a code, two burls that are not.
          L::Snapshot.new(L::State::Listed, [
            L::Row.new("notes on lenovo", "lenovo", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("Qm9u"), last_answered: AT, pairing: true),
            L::Row.new("notes on nixos", "nixos", "192.168.1.57", 7373_u16, L::Sources::Lan, fp("ab12"), last_answered: AT),
            L::Row.new("notes on jo-laptop", "jo-laptop", "192.168.1.62", 7373_u16, L::Sources::Lan, fp("c7E0"), last_answered: AT),
          ], looked_at: looked, taken_at: AT)
        when "moved"
          # REVIEW 2582, C: nixos (ab12) moved from .40 once .40 stopped
          # answering, and says so until the panel closes.
          moved = L::Row.new("notes on nixos", "nixos", "192.168.1.41", 7373_u16, L::Sources::Lan, fp("ab12"),
            last_answered: AT, moved_from: "192.168.1.40:7373")
          L::Snapshot.new(L::State::Listed, [MAC, moved, C7E0], looked_at: looked, taken_at: AT)
        when "person-moved"
          # Type their code with lenovo moved, as the Serve list says it.
          L::Snapshot.new(L::State::Listed, [
            L::Row.new("notes on lenovo", "lenovo", "192.168.1.41", 7373_u16, L::Sources::Lan, fp("Qm9u"), last_answered: AT,
              pairing: true, moved_from: "192.168.1.40:7373"),
            L::Row.new("notes on nixos", "nixos", "192.168.1.57", 7373_u16, L::Sources::Lan, fp("ab12"), last_answered: AT),
            L::Row.new("notes on jo-laptop", "jo-laptop", "192.168.1.62", 7373_u16, L::Sources::Lan, fp("c7E0"), last_answered: AT),
          ], looked_at: looked, taken_at: AT)
        when "new-key"
          # Plan 2622, HK6d, frame F6d: two computers announce a new key
          # and show its four characters; the third is on an older burl
          # and shows its old key's.
          L::Snapshot.new(L::State::Listed, [
            L::Row.new("burl on pauls-mbp", "pauls-mbp", "192.168.1.23", 7373_u16, L::Sources::Lan, fp("Qm9u"),
              last_answered: AT, new_fingerprint: fp2("T4kW")),
            L::Row.new("notes on nixos", "nixos", "192.168.1.40", 7373_u16, L::Sources::Lan, fp("ab12"),
              last_answered: AT, new_fingerprint: fp2("y3TY")),
            C7E0,
          ], looked_at: looked, taken_at: AT)
        when "reasking"
          L::Snapshot.new(L::State::Listed, [MAC, AB12, C7E0], look_progress: 0.4, looked_at: AT - 15.seconds, taken_at: AT)
        end
      end
    end

    @[Part("window")]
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
      # "pull-pin-rebuilding:<bytes>" holds a diff pull's second state:
      # that many bytes received and home's copy being rebuilt here.
      # "pull-pin-fetched:FILE" holds a fetch that finished with that file
      # beside the notebook, and "copy-by-hand:FILE" changes a line of one
      # behind burl (plan 2542; app_import_unsigned.cr).
      # "pull-pin-older:<computer>" holds Pull's stop at a computer that
      # offers no new key (plan 2622, HK6a).
      # "pull-pin-related:<met|first|wide>" holds Pull's answer from a
      # computer that offers one (plan 2622, HK6d).
      # "send-pin-<state>" does the same for Send's states (`#run_send_pin`).
      # "get-pin:<code|second|fetching|offer|row>" holds Get notebook's states,
      # with no computer behind them (`#pin_get!`).
      # "sync-pin:<state>" does it for the footer's Sync (`#pin_sync!`).
      # "pair-said:<state>" shows what the panel says of a pairing that is
      # done (`#run_pair_said`).
      # "sign-key-pin-<state>" does it for the Sign button's (`#run_sign_key_pin`).
      private def run_disc_step(step : String) : Bool
        if step.starts_with?("disc-linked:")
          snap = DiscFixtures.remembered_snapshot(step[12..]) || raise "no discovery fixture #{step[12..].inspect}"
          use_discovery_source!(Burl::Discovery::FakeListing.new(snap))
          pin_linked_computers!(DiscFixtures.linked(finished: step != "disc-linked:remembered-unfinished"))
          fill_last_synced!
        elsif step.starts_with?("disc:")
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
        elsif step.starts_with?("pull-pin-fetched:")
          pin_pull_fetched!(File.join(File.dirname(@db.path), step[17..]))
        elsif step.starts_with?("copy-by-hand:")
          script_copy_by_hand!(step[13..])
        elsif step.starts_with?("pull-pin-rebuilding:")
          pin_pull_rebuilding!(step[20..].to_i64)
        elsif step.starts_with?("pull-pin-older:")
          pin_pull_older!(step[15..])
        elsif step.starts_with?("pull-pin-related:")
          pin_pull_related!(step[17..])
        elsif step.starts_with?("get-row:")
          press_get_row!(step[8..].to_i)
        elsif step.starts_with?("get-open-here:")
          pin_get_open_here!(step[14..].to_i)
        elsif step.starts_with?("get-pin:")
          pin_get!(step[8..])
        elsif step.starts_with?("sync-pin:")
          pin_sync!(step[9..])
        elsif step.starts_with?("pair-said:")
          run_pair_said(step[10..])
        elsif step.starts_with?("pair-pin-")
          run_pair_pin(step[9..])
        elsif step.starts_with?("send-pin-")
          run_send_pin(step[9..])
        elsif step.starts_with?("sign-key-pin-")
          run_sign_key_pin(step[13..])
        else
          # The proposal pane's `proposal-pin-key-sender`, a fixture of the
          # same kind (app_proposals_sender.cr).
          return run_proposal_pin_step(step)
        end
        true
      end
    end
  end
end
