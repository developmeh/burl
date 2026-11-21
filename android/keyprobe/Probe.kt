package co.burl.keyprobe

import android.app.Activity
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Log
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.AlgorithmParameterSpec
import java.security.spec.ECGenParameterSpec
import java.security.spec.NamedParameterSpec

// Tries each spelling that might make an Ed25519 key in the Keystore, and
// for each one that works: where the key lives, whether it can leave, which
// Signature names sign with it, and the signature over the message passed
// as hex in the "msg" extra. Results go to logcat (tag keyprobe) and to
// files/ (results.txt, and each key's attestation chain as DER), which
// `adb shell run-as co.burl.keyprobe` reads.
class Probe : Activity() {
    private val out = StringBuilder()

    private fun say(s: String) {
        out.append(s).append('\n')
        Log.i("keyprobe", s)
    }

    private fun hex(b: ByteArray?): String = b?.joinToString("") { "%02x".format(it) } ?: "null"

    private fun unhex(s: String): ByteArray =
        ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val msg = intent.getStringExtra("msg")?.let(::unhex) ?: "burl keyprobe".toByteArray()
        say("device ${android.os.Build.MODEL} sdk ${android.os.Build.VERSION.SDK_INT}")
        say("msg ${hex(msg)}")
        if (intent.getStringExtra("only") == "phonekey") {
            phoneKey(msg)
            File(filesDir, "results.txt").writeText(out.toString())
            say("done")
            setContentView(ScrollView(this).apply { addView(TextView(this@Probe).apply { text = out }) })
            return
        }
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val variants: List<Triple<String, String, AlgorithmParameterSpec?>> = listOf(
            Triple("v1", "EC", ECGenParameterSpec("ed25519")),
            Triple("v2", "EC", NamedParameterSpec.ED25519),
            Triple("v3", "Ed25519", null),
            Triple("v4", "Ed25519", NamedParameterSpec.ED25519),
            Triple("v5", "EdDSA", null),
        )
        for ((tag, alg, spec) in variants) trial(ks, tag, alg, spec, false, msg)
        // StrongBox: KeyMint's own text says it does not do curve 25519.
        trial(ks, "sb", "EC", ECGenParameterSpec("ed25519"), true, msg)
        File(filesDir, "results.txt").writeText(out.toString())
        say("done")
        setContentView(ScrollView(this).apply { addView(TextView(this@Probe).apply { text = out }) })
    }

    private fun trial(ks: KeyStore, tag: String, alg: String, spec: AlgorithmParameterSpec?,
                      strongBox: Boolean, msg: ByteArray) {
        val alias = "probe-$tag"
        try {
            ks.deleteEntry(alias)
            val b = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setDigests(KeyProperties.DIGEST_NONE)
                .setAttestationChallenge("burl-droidkey-probe".toByteArray())
            if (spec != null) b.setAlgorithmParameterSpec(spec)
            if (strongBox) b.setIsStrongBoxBacked(true)
            val g = KeyPairGenerator.getInstance(alg, "AndroidKeyStore")
            g.initialize(b.build())
            val kp = g.generateKeyPair()
            say("$tag $alg spec=${spec?.javaClass?.simpleName} gen OK pub.alg=${kp.public.algorithm} pub.format=${kp.public.format}")
            say("$tag pub.encoded ${hex(kp.public.encoded)}")
            say("$tag priv.class ${kp.private.javaClass.name} priv.encoded ${hex(kp.private.encoded)}")
            info(tag, kp.private)
            val chain = ks.getCertificateChain(alias)
            say("$tag attestation chain ${chain?.size ?: 0} certs")
            chain?.forEachIndexed { i, c -> File(filesDir, "$tag-chain-$i.der").writeBytes(c.encoded) }
            for (sname in listOf("Ed25519", "EdDSA", "NONEwithEdDSA", "NONEwithECDSA")) {
                try {
                    val s = Signature.getInstance(sname)
                    s.initSign(kp.private)
                    s.update(msg)
                    val sig = s.sign()
                    val v = Signature.getInstance(sname).apply { initVerify(kp.public); update(msg) }.verify(sig)
                    say("$tag sign $sname OK len=${sig.size} selfverify=$v sig ${hex(sig)}")
                } catch (e: Exception) {
                    say("$tag sign $sname FAIL ${e.javaClass.simpleName}: ${e.message}")
                }
            }
        } catch (e: Throwable) {
            say("$tag $alg spec=${spec?.javaClass?.simpleName} strongbox=$strongBox gen FAIL ${e.javaClass.name}: ${e.message}")
            e.cause?.let { say("$tag   cause ${it.javaClass.name}: ${it.message}") }
        }
    }

    // The app's own PhoneKey (co.burl.droid.PhoneKey), run in this package:
    // a read-only load before any key exists, then make, reload, and sign.
    private fun phoneKey(msg: ByteArray) {
        val before = co.burl.droid.PhoneKey.load(create = false)
        say("pk read-only before: ${if (before == null) "none" else before.javaClass.simpleName}")
        val first = co.burl.droid.PhoneKey.load()
        val second = co.burl.droid.PhoneKey.load()
        for ((tag, loaded) in listOf("pk1" to first, "pk2" to second)) {
            when (loaded) {
                is co.burl.droid.PhoneKey.Loaded.Ok -> {
                    val sig = loaded.key.sign(msg)
                    say("$tag ok raw ${hex(loaded.key.publicKey)} level ${loaded.key.level} sig ${sig.size} ${hex(sig)}")
                }
                is co.burl.droid.PhoneKey.Loaded.Refused -> say("$tag refused: ${loaded.reason}")
                null -> say("$tag null")
            }
        }
    }

    private fun info(tag: String, priv: PrivateKey) {
        try {
            val ki = KeyFactory.getInstance(priv.algorithm, "AndroidKeyStore").getKeySpec(priv, KeyInfo::class.java)
            say("$tag keyinfo securityLevel=${ki.securityLevel} (1=TEE 2=StrongBox 0=software -2=unknown_secure) size=${ki.keySize} origin=${ki.origin}")
        } catch (e: Exception) {
            say("$tag keyinfo FAIL ${e.javaClass.simpleName}: ${e.message}")
        }
    }
}
