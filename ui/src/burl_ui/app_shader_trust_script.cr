require "./app"
require "./shader_gate"

module Burl
  module UI
    class App
      # SHADER-TRUST's script steps (plan 411, REVIEW 2247), true when `step`
      # was one. Steps, not actions, so no person can reach them:
      #
      # - `shader-signed:<person>:<shader>` signs the shader's current source
      #   as <person> would from their app, with the scenario key
      #   `App.scenario_person_key` mints for that name, and records their
      #   key in the file. Whether it then draws is the gate's answer: only
      #   if <person> is trusted at `trusted` here (`trust-person:`).
      # - `shader-stopped:<shader>` stands for burl having died while
      #   drawing it, as `FirstDraw.recover!` records at the next start.
      def run_shader_trust_step?(step : String) : Bool
        name, _, arg = step.partition(':')
        case name
        when "shader-signed"
          person, _, shader = arg.partition(':')
          script_sign_shader!(person, shader)
        when "shader-stopped"
          verdict = @shader_verdicts[arg]? || raise "shader-stopped: no shader #{arg}"
          @shader_trust.stop!(shader_trust_key, verdict.hash)
          @shader_trust.save(@shader_trust_path)
          @shader_offer_dismissed = false
          decide_shaders!
        else
          return false
        end
        true
      end

      private def script_sign_shader!(person : String, shader : String) : Nil
        source = Burl::Shaders.new(@db.db, nil).find(shader).try(&.source) || raise "shader-signed: no shader #{shader}"
        key = App.scenario_person_key(person)
        public_key = key.raw_public_key
        root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, person, "")
        hash = Burl::ShaderWrites.hash_of(source)
        statement = Burl::ShaderWrites.statement(hash, person, "ui", person, root.fingerprint)
        signature = key.sign(Burl::Identity.signed_data(statement))
        Burl::WriteTransaction.open(@db.db) do |tx|
          Burl::Identity.record_root!(tx, root)
          tx.exec "INSERT OR IGNORE INTO shader_writes (source_hash, author, client, host, key_fingerprint, signature) " \
                  "VALUES (?, ?, 'ui', ?, ?, ?)", hash, person, person, root.fingerprint, signature
        end
        redecide_shaders!
      end
    end
  end
end
