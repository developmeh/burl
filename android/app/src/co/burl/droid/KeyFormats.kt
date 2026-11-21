package co.burl.droid

// The two byte formats this phone's key comes back in from the Android
// Keystore (plan 1507, SLICE DROID-KEY), measured on the S24 on 2026-11-20
// (note 1624). Plain Kotlin with no Android imports, so the build's JVM
// test (test/KeyFormatsTest.kt) runs it.

// The public key, as an X.509 SubjectPublicKeyInfo. burl stores the raw 32
// bytes, so this checks the 12-byte Ed25519 header (RFC 8410: the OID
// 1.3.101.112 and a 33-byte BIT STRING) and takes what follows. Anything
// else is refused: on the S24, KeyPairGenerator "Ed25519" with no
// parameter spec quietly makes a P-256 key, and that must never be taken
// for this phone's key.
object Ed25519Spki {
    private val HEADER = byteArrayOf(0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00)

    fun raw(spki: ByteArray): ByteArray? {
        if (spki.size != HEADER.size + 32) return null
        if (!spki.copyOfRange(0, HEADER.size).contentEquals(HEADER)) return null
        return spki.copyOfRange(HEADER.size, spki.size)
    }
}

// Where the key lives, read off its attestation certificate. KeyInfo cannot
// answer for an Ed25519 key on the S24 (its KeyFactory does not know the
// OID), so the shell reads the KeyDescription extension
// (1.3.6.1.4.1.11129.2.1.17) instead: getExtensionValue's OCTET STRING,
// around SEQUENCE { attestationVersion INTEGER, attestationSecurityLevel
// ENUMERATED, keyMintVersion INTEGER, keyMintSecurityLevel ENUMERATED, ... }.
// The fourth field is the one read: where KeyMint holds the key.
object Attestation {
    const val OID = "1.3.6.1.4.1.11129.2.1.17"

    enum class Level { SOFTWARE, TEE, STRONGBOX, UNKNOWN }

    fun keyMintLevel(extensionValue: ByteArray?): Level {
        val der = extensionValue ?: return Level.UNKNOWN
        val outer = Der(der, 0, der.size)
        val description = outer.next(0x04) ?: return Level.UNKNOWN
        val sequence = description.next(0x30) ?: return Level.UNKNOWN
        sequence.next(0x02) ?: return Level.UNKNOWN
        sequence.next(0x0a) ?: return Level.UNKNOWN
        sequence.next(0x02) ?: return Level.UNKNOWN
        val level = sequence.next(0x0a) ?: return Level.UNKNOWN
        if (level.end - level.at != 1) return Level.UNKNOWN
        return when (der[level.at].toInt()) {
            0 -> Level.SOFTWARE
            1 -> Level.TEE
            2 -> Level.STRONGBOX
            else -> Level.UNKNOWN
        }
    }

    // A reader over bytes [at, end): `next` takes one element of the
    // expected tag and answers a reader over its contents, or null when the
    // tag differs or a length runs past the end.
    private class Der(val bytes: ByteArray, var at: Int, val end: Int) {
        fun next(tag: Int): Der? {
            if (at + 2 > end || (bytes[at].toInt() and 0xff) != tag) return null
            var length = bytes[at + 1].toInt() and 0xff
            var start = at + 2
            if (length >= 0x80) {
                val count = length and 0x7f
                if (count == 0 || count > 3 || start + count > end) return null
                length = 0
                for (i in 0 until count) length = (length shl 8) or (bytes[start + i].toInt() and 0xff)
                start += count
            }
            if (start + length > end) return null
            at = start + length
            return Der(bytes, start, start + length)
        }
    }
}
