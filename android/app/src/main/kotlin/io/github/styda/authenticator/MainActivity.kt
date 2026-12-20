package io.github.styda.authenticator

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL = "io.github.styda.authenticator/platform"
        private const val KEY_ALIAS = "offline2fa_biometric_key"
        private const val SECURE_PREFS = "offline2fa_secure"
        private const val KEY_IV = "biometric_iv"
        private const val KEY_BLOB = "biometric_blob"
    }

    private var channel: MethodChannel? = null
    private var screenReceiver: BroadcastReceiver? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "biometricAvailability" -> result.success(biometricAvailability())
                    "biometricHasEnrollment" -> result.success(hasBiometricEnrollment())
                    "biometricEnable" -> {
                        val secret = call.argument<String>("secret")
                        val title = call.argument<String>("title") ?: ""
                        val cancel = call.argument<String>("cancel") ?: "Cancel"
                        if (secret.isNullOrEmpty()) {
                            result.success(false)
                        } else {
                            enableBiometric(secret, title, cancel, result)
                        }
                    }
                    "biometricUnlock" -> {
                        val title = call.argument<String>("title") ?: ""
                        val cancel = call.argument<String>("cancel") ?: "Cancel"
                        unlockWithBiometric(title, cancel, result)
                    }
                    "biometricDisable" -> {
                        disableBiometric()
                        result.success(true)
                    }
                    "copySensitive" -> {
                        copySensitive(call.argument<String>("text") ?: "")
                        result.success(true)
                    }
                    "clearClipboardIfMatches" -> {
                        val text = call.argument<String>("text") ?: ""
                        result.success(clearClipboardIfMatches(text))
                    }
                    else -> result.notImplemented()
                }
            } catch (exception: Exception) {
                result.error("platform_error", exception.message, null)
            }
        }
        registerScreenReceiver()
    }

    override fun onDestroy() {
        screenReceiver?.let { receiver ->
            runCatching { unregisterReceiver(receiver) }
        }
        screenReceiver = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }

    private fun registerScreenReceiver() {
        if (screenReceiver != null) {
            return
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                    channel?.invokeMethod("screenOff", null)
                }
            }
        }
        screenReceiver = receiver
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
    }

    private fun biometricAvailability(): String {
        val manager = BiometricManager.from(this)
        return when (manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)) {
            BiometricManager.BIOMETRIC_SUCCESS -> "available"
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> "notEnrolled"
            BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> "noHardware"
            else -> "unavailable"
        }
    }

    private fun hasBiometricEnrollment(): Boolean {
        val prefs = getSharedPreferences(SECURE_PREFS, Context.MODE_PRIVATE)
        val iv = prefs.getString(KEY_IV, null)
        val blob = prefs.getString(KEY_BLOB, null)
        if (iv.isNullOrEmpty() || blob.isNullOrEmpty()) {
            return false
        }
        return getExistingKey() != null
    }

    private fun getExistingKey(): SecretKey? {
        return try {
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        } catch (exception: Exception) {
            null
        }
    }

    private fun createKey(): SecretKey {
        val existing = getExistingKey()
        if (existing != null) {
            return existing
        }
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore"
        )
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG
            )
        } else {
            builder.setUserAuthenticationValidityDurationSeconds(-1)
        }
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun deleteKey() {
        runCatching {
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (keyStore.containsAlias(KEY_ALIAS)) {
                keyStore.deleteEntry(KEY_ALIAS)
            }
        }
    }

    private fun clearEnrollment() {
        getSharedPreferences(SECURE_PREFS, Context.MODE_PRIVATE).edit()
            .remove(KEY_IV)
            .remove(KEY_BLOB)
            .apply()
    }

    private fun disableBiometric() {
        deleteKey()
        clearEnrollment()
    }

    private fun buildPromptInfo(title: String, cancel: String): BiometricPrompt.PromptInfo {
        val builder = BiometricPrompt.PromptInfo.Builder()
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setNegativeButtonText(cancel)
        if (title.isNotEmpty()) {
            builder.setTitle(title)
        }
        return builder.build()
    }

    private fun enableBiometric(
        secretBase64: String,
        title: String,
        cancel: String,
        result: MethodChannel.Result
    ) {
        var replied = false
        try {
            val secretBytes = Base64.decode(secretBase64, Base64.NO_WRAP)
            if (secretBytes.isEmpty()) {
                result.success(false)
                return
            }
            deleteKey()
            clearEnrollment()
            val key = createKey()
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val prompt = BiometricPrompt(
                this,
                ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authenticationResult: BiometricPrompt.AuthenticationResult
                    ) {
                        if (replied) return
                        replied = true
                        try {
                            val authCipher = authenticationResult.cryptoObject?.cipher ?: cipher
                            val iv = authCipher.iv
                            val encrypted = authCipher.doFinal(secretBytes)
                            getSharedPreferences(SECURE_PREFS, Context.MODE_PRIVATE).edit()
                                .putString(KEY_IV, Base64.encodeToString(iv, Base64.NO_WRAP))
                                .putString(KEY_BLOB, Base64.encodeToString(encrypted, Base64.NO_WRAP))
                                .apply()
                            result.success(true)
                        } catch (exception: Exception) {
                            clearEnrollment()
                            result.success(false)
                        } finally {
                            secretBytes.fill(0)
                        }
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        if (replied) return
                        replied = true
                        secretBytes.fill(0)
                        result.success(false)
                    }

                    override fun onAuthenticationFailed() {
                        // Keep showing the prompt; the user can retry.
                    }
                }
            )
            prompt.authenticate(
                buildPromptInfo(title, cancel),
                BiometricPrompt.CryptoObject(cipher)
            )
        } catch (exception: Exception) {
            if (!replied) {
                replied = true
                result.success(false)
            }
        }
    }

    private fun unlockWithBiometric(
        title: String,
        cancel: String,
        result: MethodChannel.Result
    ) {
        val prefs = getSharedPreferences(SECURE_PREFS, Context.MODE_PRIVATE)
        val ivBase64 = prefs.getString(KEY_IV, null)
        val blobBase64 = prefs.getString(KEY_BLOB, null)
        if (ivBase64.isNullOrEmpty() || blobBase64.isNullOrEmpty()) {
            result.success(mapOf("status" to "unavailable"))
            return
        }
        val key = getExistingKey()
        if (key == null) {
            clearEnrollment()
            result.success(mapOf("status" to "unavailable"))
            return
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        try {
            cipher.init(
                Cipher.DECRYPT_MODE,
                key,
                GCMParameterSpec(128, Base64.decode(ivBase64, Base64.NO_WRAP))
            )
        } catch (exception: KeyPermanentlyInvalidatedException) {
            disableBiometric()
            result.success(mapOf("status" to "invalidated"))
            return
        } catch (exception: Exception) {
            disableBiometric()
            result.success(mapOf("status" to "unavailable"))
            return
        }

        var replied = false
        val prompt = BiometricPrompt(
            this,
            ContextCompat.getMainExecutor(this),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authenticationResult: BiometricPrompt.AuthenticationResult
                ) {
                    if (replied) return
                    replied = true
                    try {
                        val authCipher = authenticationResult.cryptoObject?.cipher ?: cipher
                        val plain = authCipher.doFinal(
                            Base64.decode(blobBase64, Base64.NO_WRAP)
                        )
                        val secret = Base64.encodeToString(plain, Base64.NO_WRAP)
                        plain.fill(0)
                        result.success(mapOf("status" to "success", "secret" to secret))
                    } catch (exception: Exception) {
                        disableBiometric()
                        result.success(mapOf("status" to "invalidated"))
                    }
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    if (replied) return
                    replied = true
                    when (errorCode) {
                        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                        BiometricPrompt.ERROR_USER_CANCELED,
                        BiometricPrompt.ERROR_CANCELED -> {
                            result.success(mapOf("status" to "cancelled"))
                        }
                        BiometricPrompt.ERROR_NO_BIOMETRICS,
                        BiometricPrompt.ERROR_HW_NOT_PRESENT,
                        BiometricPrompt.ERROR_HW_UNAVAILABLE -> {
                            disableBiometric()
                            result.success(mapOf("status" to "unavailable"))
                        }
                        BiometricPrompt.ERROR_LOCKOUT,
                        BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> {
                            result.success(mapOf("status" to "failed"))
                        }
                        else -> result.success(mapOf("status" to "failed"))
                    }
                }

                override fun onAuthenticationFailed() {
                    // Keep showing the prompt; the user can retry.
                }
            }
        )
        prompt.authenticate(
            buildPromptInfo(title, cancel),
            BiometricPrompt.CryptoObject(cipher)
        )
    }

    private fun copySensitive(text: String) {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText("verification_code", text)
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        clipboard.setPrimaryClip(clip)
    }

    private fun clearClipboardIfMatches(expected: String): Boolean {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        if (!clipboard.hasPrimaryClip()) {
            return false
        }
        val clip = clipboard.primaryClip ?: return false
        if (clip.itemCount <= 0) {
            return false
        }
        val current = clip.getItemAt(0).coerceToText(this).toString()
        if (current != expected) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
        }
        return true
    }
}
