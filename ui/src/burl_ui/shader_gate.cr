require "burl-backend/burl"
require "./shader_trust"
require "./shader_inventory"

module Burl
  module UI
    # Which of a file's shaders may draw, one at a time (plan 411, REVIEW
    # 2247, SHADER-TRUST). `App#adopt_shader_sources!` asks this whenever
    # the file's shaders or this person's decisions change, and every
    # draw path asks the answer (`App#shader_enabled?`).
    #
    # In order, for each shader:
    #
    # 1. **Off** -- this person turned the file off in Settings (item 3
    #    A). Nothing draws, whoever signed it.
    # 2. **Stopped** -- burl died while drawing this source here (item 4
    #    A, `FirstDraw`). It stays off until turned on.
    # 3. **Signed** -- a signature from a key whose shaders count here
    #    covers this exact source (`Burl::ShaderWrites.in_force`): yours,
    #    a linked machine's, or a person's at `trusted`.
    # 4. **Allowed** -- this person allowed this exact source with
    #    Enable, or the whole set before per-shader allows existed.
    # 5. **Waiting** -- none of those. The strip asks about it, naming who
    #    changed it when a signature proves who did.
    module ShaderGate
      enum Why
        Off
        Stopped
        Signed
        Allowed
        Waiting
      end

      # One shader's answer. `signed` says whose signature lets it draw;
      # `writer` names who changed a shader that does not draw, from a
      # signature that checks out, or nil when nothing proves who did.
      record Verdict, name : String, hash : String, why : Why,
        signed : Burl::ShaderWrites::Signed? = nil, writer : String? = nil do
        def draws? : Bool
          why.signed? || why.allowed?
        end
      end

      # The verdict for every shader in `sources`, by name, in `sources`'
      # order. `signed` and `writer` are `Burl::ShaderWrites`' answers in
      # the app; a spec passes its own.
      def self.decide(sources : Hash(String, String), store : ShaderTrust::Store, file_key : String,
                      signed : Proc(String, Burl::ShaderWrites::Signed?),
                      writer : Proc(String, String?)) : Hash(String, Verdict)
        whole = store.trusted?(file_key, ShaderTrust.digest(ShaderInventory.sources_of(sources)))
        off = store.off?(file_key)
        stopped = store.stopped_in(file_key)
        sources.to_h do |name, source|
          hash = Burl::Shader.content_hash_of(source)
          verdict =
            if off
              Verdict.new(name, hash, Why::Off)
            elsif stopped.includes?(hash)
              Verdict.new(name, hash, Why::Stopped, writer: writer.call(source))
            elsif by = signed.call(source)
              Verdict.new(name, hash, Why::Signed, signed: by)
            elsif whole || store.allowed?(file_key, hash)
              Verdict.new(name, hash, Why::Allowed)
            else
              Verdict.new(name, hash, Why::Waiting, writer: writer.call(source))
            end
          {name, verdict}
        end
      end

      # The strip's sentence about `waiting`, the shaders that wait (REVIEW
      # 2247 item 2 A, wordings a, b and c). Names only a writer whose
      # signature checks out; with none, names no one.
      def self.offer_message(waiting : Array(Verdict)) : String
        count = waiting.size
        icons = count == 1 ? "1 shader icon" : "#{count} shader icons"
        code = count == 1 ? "It is code, and it runs on your GPU." : "They are code, and they run on your GPU."
        names = waiting.compact_map(&.writer).uniq!
        return "This file carries #{icons} from someone you have not trusted. #{code}" if names.empty?
        others = names.size - 1 + (waiting.any?(&.writer.nil?) ? 1 : 0)
        who = others == 0 ? names.first : "#{names.first} and #{others} #{others == 1 ? "other" : "others"}"
        "#{who} changed #{icons} in this file. #{code}"
      end

      # The strip after burl died drawing `stopped` (item 4 A). Names the
      # first; a second in the same frame is counted, not named.
      def self.stopped_message(stopped : Array(Verdict)) : String
        first = stopped.first
        from = first.writer.try { |w| ", from #{w}" } || ""
        more = stopped.size > 1 ? " and #{stopped.size - 1} more" : ""
        verb = stopped.size > 1 ? "They stay" : "It stays"
        %(burl closed while drawing "#{first.name}"#{from}#{more}. #{verb} off in this file until you turn #{stopped.size > 1 ? "them" : "it"} on.)
      end

      # The Settings row's note under "N shaders, ..." (item 3 A's frame),
      # or nil for none. Every shader signed by one person reads whose
      # signature it is; a mix names who changed what waits.
      def self.settings_note(verdicts : Array(Verdict)) : String?
        return nil if verdicts.empty?
        drawing = verdicts.select(&.draws?)
        waiting = verdicts.reject(&.draws?)
        if waiting.empty?
          signers = verdicts.map(&.signed)
          return nil unless signers.all? && (first = signers.first)
          return nil unless signers.all? { |s| s.try(&.fingerprint) == first.fingerprint }
          them = verdicts.size == 1 ? "it" : "them"
          return case first.how
          when "yours"  then "You signed #{them} on this machine."
          when "linked" then "#{first.name} signed #{them}. It is one of your machines."
          else               "#{first.name} signed #{them}. You trust #{first.name}."
          end
        end
        return nil if drawing.empty?
        count = waiting.size
        wait = count == 1 ? "It waits for Enable." : "They wait for Enable."
        names = waiting.compact_map(&.writer).uniq!
        return "#{count} #{count == 1 ? "waits" : "wait"} for Enable." if names.empty?
        others = names.size - 1 + (waiting.any?(&.writer.nil?) ? 1 : 0)
        who = others == 0 ? names.first : "#{names.first} and #{others} #{others == 1 ? "other" : "others"}"
        "#{who} changed #{count}. #{wait}"
      end
    end
  end
end
