module Burl
  module UI
    # **"Their shaders run."** Trusting a person lets their shaders run
    # without asking (Paul, REVIEW 2187 question 15; built by slice
    # SHADER-TRUST, REVIEW 2247, `ShaderGate`). This constant gated the
    # words, in `ShaderFeature::ENABLED`'s style, until the change that made
    # them true, which turned it on.
    #
    # It gates text only: the trusted row's line, the Trusted choice in Add
    # a person's key, and the remove confirmation's line about shaders.
    module TrustedShaders
      ENABLED = true

      @@forced = false

      # `ENABLED`, or the render harness's `trusted-shaders-on` step, so the
      # frames keep a golden of each wording.
      def self.on? : Bool
        ENABLED || @@forced
      end

      def self.force! : Nil
        @@forced = true
      end

      def self.unforce! : Nil
        @@forced = false
      end
    end
  end
end
