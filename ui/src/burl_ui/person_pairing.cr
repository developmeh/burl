module Burl
  module UI
    # **Adding a person by pairing is on** since slice PAIR-PERSON built it
    # (plan 411, REVIEW 2187 frames trust-p2 to trust-p4; the screens are
    # `app_person_pair.cr`). This constant is the whole of the switch, in
    # `ShaderFeature::ENABLED`'s style: it is fixed when burl is built, so
    # no environment variable can show or hide a control.
    #
    # Off, "Add a person's key..." opens the paste dialog (trust-t2-add-key)
    # directly. On, the button reads "Add a person..." and offers Show a
    # code, Type their code and Paste a key... (trust-p1-add-person).
    module PersonPairing
      ENABLED = true

      @@forced = false

      # `ENABLED`, or a harness forcing it: the render harness's
      # `person-pairing-on` step, so the P1 frame keeps a golden while the
      # switch is off.
      def self.on? : Bool
        ENABLED || @@forced
      end

      # For specs and for the `person-pairing-on` step, which is a step
      # and not an action so no person can arm it.
      def self.force! : Nil
        @@forced = true
      end

      def self.unforce! : Nil
        @@forced = false
      end
    end
  end
end
