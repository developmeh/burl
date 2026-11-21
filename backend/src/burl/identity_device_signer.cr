require "./identity"

module Burl
  module Identity
    # What signs for a root: the ssh-agent `Signer` on a desktop, or the
    # `DeviceSigner` on a phone. The one call is `#sign`, which returns
    # the 64-byte Ed25519 signature over `Identity.signed_data(statement)`
    # after checking it against the root's public key, or raises a
    # `SignRefused`.
    module Signs
      abstract def root : Root
      abstract def sign(statement : Bytes) : Bytes
    end

    class Signer
      include Signs
    end

    # The device refused to sign: the Keystore's own words, carried as
    # they came. Like every `SignRefused`, the write that asked rolls back.
    class DeviceRefused < SignRefused
    end

    # A root whose private key lives in a device's keystore and never
    # leaves it (plan 1507, SLICE DROID-KEY, note 1561). On Android the key
    # is in the Keystore's TEE (measured on the S24, note 1624), so the
    # engine cannot sign by itself: it hands SSHSIG's signed data to
    # `@sign_data`, the shell's `Signature.sign`, and checks the reply as
    # `Signer` checks the agent's.
    class DeviceSigner
      include Signs

      getter root : Root

      def initialize(@root : Root, @sign_data : Proc(Bytes, Bytes))
      end

      def sign(statement : Bytes) : Bytes
        signature = begin
          @sign_data.call(Identity.signed_data(statement))
        rescue ex : SignRefused
          raise ex
        rescue ex
          raise DeviceRefused.new("this device would not sign with #{@root.fingerprint}: #{ex.message}")
        end
        unless signature.size == 64
          raise BadSignature.new("this device answered with #{signature.size} bytes, not a 64-byte Ed25519 signature; nothing was written")
        end
        unless Identity.verify?(@root.public_key, statement, signature)
          raise BadSignature.new("this device's signature does not verify against #{@root.fingerprint}; nothing was written")
        end
        signature
      end
    end
  end
end
