package co.burl.droid

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec

// This phone's machine key (plan 1507, SLICE DROID-KEY, note 1561). It is
// made once, inside the Android Keystore, and never leaves it: there is no
// export, and the private key's getEncoded() is null (measured on the S24,
// note 1624). The engine signs through `sign`, called from libburl over
// JNI, so the Crystal side never holds the private key.
//
// The spelling is the one that works on the S24: KeyPairGenerator "EC" in
// "AndroidKeyStore" with ECGenParameterSpec("ed25519"), signed with
// Signature "Ed25519". The key that comes back is checked to really be
// Ed25519 (`Ed25519Spki.raw`), because another spelling quietly makes a
// P-256 key. Anything that fails is a `Refused`, which the app shows as
// k9 (REVIEW 1625 Q4): it never falls back to a key held in a file.
class PhoneKey private constructor(
    // The raw 32-byte Ed25519 public key, as burl stores a root.
    val publicKey: ByteArray,
    // Where KeyMint holds it, read off the key's attestation (k2's box).
    val level: Attestation.Level,
    private val privateKey: PrivateKey,
) {
    // The 64-byte Ed25519 signature over `data`. The engine hands it
    // Identity.signed_data(statement) and checks the answer itself.
    fun sign(data: ByteArray): ByteArray = Signature.getInstance(SIGNATURE).run {
        initSign(privateKey)
        update(data)
        sign()
    }

    sealed class Loaded {
        class Ok(val key: PhoneKey) : Loaded()
        class Refused(val reason: String) : Loaded()
    }

    companion object {
        const val ALIAS = "burl-machine"
        const val SIGNATURE = "Ed25519"

        // The key under ALIAS, made first if there is none. `create` false
        // only reads, and answers null when there is none: an answer signs
        // with the key pairing made, and never makes one itself.
        fun load(create: Boolean = true): Loaded? {
            val store = try {
                KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            } catch (e: Exception) {
                return Loaded.Refused("the Android Keystore would not open: ${e.message}")
            }
            if (!store.containsAlias(ALIAS)) {
                if (!create) return null
                try {
                    val generator = KeyPairGenerator.getInstance("EC", "AndroidKeyStore")
                    generator.initialize(
                        KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                            .setAlgorithmParameterSpec(ECGenParameterSpec("ed25519"))
                            .setDigests(KeyProperties.DIGEST_NONE)
                            .setAttestationChallenge(ALIAS.toByteArray())
                            .build())
                    generator.generateKeyPair()
                } catch (e: Exception) {
                    return Loaded.Refused("this phone's Keystore would not make an Ed25519 key: ${e.message ?: e.javaClass.simpleName}")
                }
            }
            val entry = try {
                store.getEntry(ALIAS, null) as? KeyStore.PrivateKeyEntry
            } catch (e: Exception) {
                null
            } ?: return Loaded.Refused("the Keystore holds $ALIAS but would not hand it back")
            val raw = Ed25519Spki.raw(entry.certificate.publicKey.encoded)
            if (raw == null) {
                // Not Ed25519: never this phone's key. Removed, so the next
                // try makes a fresh one rather than meeting it again.
                store.deleteEntry(ALIAS)
                return Loaded.Refused("this phone's Keystore made a ${entry.certificate.publicKey.algorithm} key, not Ed25519")
            }
            val leaf = store.getCertificateChain(ALIAS)?.firstOrNull() as? X509Certificate
            val level = Attestation.keyMintLevel(leaf?.getExtensionValue(Attestation.OID))
            return Loaded.Ok(PhoneKey(raw, level, entry.privateKey))
        }
    }
}
