package com.sabzeewala.apps

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import androidx.core.content.ContextCompat
import com.google.android.gms.auth.api.identity.GetPhoneNumberHintIntentRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val AUTH_ASSIST_CHANNEL = "com.sabzeewala.apps/auth_assist"
        private const val REQ_PHONE_HINT = 1001
        private const val REQ_SMS_CONSENT = 1002
    }

    private var authChannel: MethodChannel? = null
    private var pendingPhoneHintResult: MethodChannel.Result? = null
    private var smsConsentReceiver: BroadcastReceiver? = null
    private var isSmsReceiverRegistered = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        authChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUTH_ASSIST_CHANNEL)
        authChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPhoneNumberHint" -> startPhoneNumberHint(result)
                "startSmsOtpListener" -> {
                    startSmsUserConsent()
                    result.success(true)
                }
                "stopSmsOtpListener" -> {
                    unregisterSmsConsentReceiver()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startPhoneNumberHint(result: MethodChannel.Result) {
        if (pendingPhoneHintResult != null) {
            pendingPhoneHintResult?.success(null)
            pendingPhoneHintResult = null
        }

        val request = GetPhoneNumberHintIntentRequest.builder().build()
        Identity.getSignInClient(this)
            .getPhoneNumberHintIntent(request)
            .addOnSuccessListener { pendingIntent ->
                try {
                    pendingPhoneHintResult = result
                    startIntentSenderForResult(
                        pendingIntent.intentSender,
                        REQ_PHONE_HINT,
                        null,
                        0,
                        0,
                        0
                    )
                } catch (_: Exception) {
                    pendingPhoneHintResult = null
                    result.success(null)
                }
            }
            .addOnFailureListener {
                result.success(null)
            }
    }

    private fun startSmsUserConsent() {
        unregisterSmsConsentReceiver()
        try {
            SmsRetriever.getClient(this).startSmsUserConsent(null)
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (intent?.action != SmsRetriever.SMS_RETRIEVED_ACTION) return
                    val extras = intent.extras ?: return
                    @Suppress("DEPRECATION")
                    val status = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        extras.getParcelable(SmsRetriever.EXTRA_STATUS, Status::class.java)
                    } else {
                        extras.getParcelable(SmsRetriever.EXTRA_STATUS)
                    } ?: return

                    if (status.statusCode == CommonStatusCodes.SUCCESS) {
                        @Suppress("DEPRECATION")
                        val consentIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            extras.getParcelable(SmsRetriever.EXTRA_CONSENT_INTENT, Intent::class.java)
                        } else {
                            extras.getParcelable(SmsRetriever.EXTRA_CONSENT_INTENT)
                        }
                        if (consentIntent != null) {
                            try {
                                startActivityForResult(consentIntent, REQ_SMS_CONSENT)
                            } catch (_: Exception) {
                                // Ignore if activity cannot display consent dialog
                            }
                        }
                    }
                }
            }
            smsConsentReceiver = receiver
            ContextCompat.registerReceiver(
                this,
                receiver,
                IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION),
                SmsRetriever.SEND_PERMISSION,
                null,
                ContextCompat.RECEIVER_EXPORTED
            )
            isSmsReceiverRegistered = true
        } catch (_: Exception) {
            // Gracefully ignore when Play Services is unavailable
        }
    }

    private fun unregisterSmsConsentReceiver() {
        if (isSmsReceiverRegistered && smsConsentReceiver != null) {
            try {
                unregisterReceiver(smsConsentReceiver)
            } catch (_: Exception) {
            }
        }
        smsConsentReceiver = null
        isSmsReceiverRegistered = false
    }

    @Deprecated("Required for FlutterActivity compatibility with startIntentSenderForResult")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PHONE_HINT) {
            val callback = pendingPhoneHintResult
            pendingPhoneHintResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                try {
                    val rawNumber = Identity.getSignInClient(this).getPhoneNumberFromIntent(data)
                    val digits = rawNumber.replace(Regex("\\D"), "")
                    val normalized = if (digits.length >= 10) digits.substring(digits.length - 10) else digits
                    callback?.success(normalized.ifEmpty { null })
                } catch (_: Exception) {
                    callback?.success(null)
                }
            } else {
                callback?.success(null)
            }
        } else if (requestCode == REQ_SMS_CONSENT) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                val message = data.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE) ?: return
                val otpMatch = Regex("(?<!\\d)\\d{4}(?!\\d)").find(message)
                val otpCode = otpMatch?.value
                if (!otpCode.isNullOrEmpty()) {
                    authChannel?.invokeMethod("onOtpReceived", otpCode)
                }
            }
        }
    }

    override fun onDestroy() {
        unregisterSmsConsentReceiver()
        pendingPhoneHintResult = null
        super.onDestroy()
    }
}
