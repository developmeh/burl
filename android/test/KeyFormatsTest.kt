import co.burl.droid.Attestation
import co.burl.droid.Ed25519Spki

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The two byte formats the phone's key comes back in
// (plan 1507, SLICE DROID-KEY, measured on the S24 in note 1624).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    fun hex(s: String) = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    fun hexOf(b: ByteArray?) = b?.joinToString("") { "%02x".format(it) }

    // The S24's own key, as the Keystore handed it back (note 1624).
    val s24 = hex("302a300506032b65700321009a2f14470fc38f881f9563fc2205722feaea0016b06e2d8b42b6bcb4b79f3db9")
    check("the S24's SPKI gives its raw 32 bytes",
        hexOf(Ed25519Spki.raw(s24)), "9a2f14470fc38f881f9563fc2205722feaea0016b06e2d8b42b6bcb4b79f3db9")
    // The P-256 key KeyPairGenerator "Ed25519" with no spec makes on the S24.
    val p256 = hex("3059301306072a8648ce3d020106082a8648ce3d03010703420004c4df1811113bdb7ab9a9b755468c20887330efd1bb3bb878652f33c18a467d170c9627699818bf38d18edad3d3bae99648a3268e2309da76eaab568d6c0813cc")
    check("a P-256 key is refused", Ed25519Spki.raw(p256), null)
    val x25519 = s24.copyOf().also { it[8] = 0x6e } // OID 1.3.101.110, X25519
    check("an X25519 key, one OID byte away, is refused", Ed25519Spki.raw(x25519), null)
    check("one byte too long is refused", Ed25519Spki.raw(s24 + byteArrayOf(0)), null)
    check("one byte short is refused", Ed25519Spki.raw(s24.copyOf(43)), null)

    // KeyDescription as getExtensionValue hands it back: an OCTET STRING
    // around SEQUENCE { attestationVersion, attestationSecurityLevel,
    // keyMintVersion, keyMintSecurityLevel, ... }. The S24's began
    // 30 82 01 1f 02 02 01 2c 0a 01 01 02 02 01 2c 0a 01 01 (version 300, TEE).
    fun description(attestLevel: Int, keyMintLevel: Int, longForm: Boolean): ByteArray {
        val rest = hex("0202012c0a01") + byteArrayOf(attestLevel.toByte()) +
            hex("0202012c0a01") + byteArrayOf(keyMintLevel.toByte()) + hex("0400")
        val seq = if (longForm) hex("3082") + byteArrayOf(0, rest.size.toByte()) + rest
                  else byteArrayOf(0x30, rest.size.toByte()) + rest
        return byteArrayOf(0x04, seq.size.toByte()) + seq
    }
    check("TEE, long-form length as the S24 wrote it",
        Attestation.keyMintLevel(description(1, 1, true)), Attestation.Level.TEE)
    check("TEE, short-form length", Attestation.keyMintLevel(description(1, 1, false)), Attestation.Level.TEE)
    check("software", Attestation.keyMintLevel(description(0, 0, false)), Attestation.Level.SOFTWARE)
    check("StrongBox", Attestation.keyMintLevel(description(2, 2, false)), Attestation.Level.STRONGBOX)
    check("the KeyMint level is the one read, not the attestation's",
        Attestation.keyMintLevel(description(1, 0, false)), Attestation.Level.SOFTWARE)
    check("no extension", Attestation.keyMintLevel(null), Attestation.Level.UNKNOWN)
    check("cut short", Attestation.keyMintLevel(description(1, 1, true).copyOf(12)), Attestation.Level.UNKNOWN)
    check("an unknown level number", Attestation.keyMintLevel(description(1, 7, false)), Attestation.Level.UNKNOWN)
    check("not an OCTET STRING", Attestation.keyMintLevel(description(1, 1, false).also { it[0] = 0x30 }),
        Attestation.Level.UNKNOWN)

    if (failures > 0) { println("$failures failure(s)"); System.exit(1) }
    println("key formats: all passed")
}
