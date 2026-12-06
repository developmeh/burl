module Burl
  module UI
    # **"Their shaders run" is not said yet.** Trusting a person is meant to
    # let their shaders run without asking (Paul, REVIEW 2187 question 15),
    # and slice SHADER-TRUST builds that. Until it lands, a trusted person's
    # shaders still wait for this file's allow (ADR-0023 section 5), so the
    # Identity dialog must not say otherwise. This constant gates the words,
    # in `ShaderFeature::ENABLED`'s style; SHADER-TRUST sets it to true in
    # the change that makes them true.
    #
    # It gates text only: the trusted row's line, the Trusted choice in Add
    # a person's key, and the remove confirmation's line about shaders.
    module TrustedShaders
      ENABLED = false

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
