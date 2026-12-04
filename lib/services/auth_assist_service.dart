import 'package:flutter/services.dart';

/// Platform bridge for native Android Phone Number Hint and SMS User Consent OTP reading.
/// Safely no-ops on platforms or test environments where Google Play Services is unavailable.
class AuthAssistService {
  static const MethodChannel _channel = MethodChannel('com.sabzeewala.apps/auth_assist');

  static void Function(String otp)? _otpCallback;

  /// Triggers the OS-provided phone number selector (user must explicitly confirm).
  static Future<String?> requestPhoneNumberHint() async {
    try {
      final result = await _channel.invokeMethod<String>('requestPhoneNumberHint');
      if (result == null) return null;
      final digits = result.replaceAll(RegExp(r'\D'), '');
      if (digits.length >= 10) {
        return digits.substring(digits.length - 10);
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Starts native SMS User Consent listening for incoming OTP SMS messages.
  static Future<void> startSmsOtpListener(void Function(String otp) onOtpReceived) async {
    _otpCallback = onOtpReceived;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onOtpReceived') {
        final raw = call.arguments?.toString() ?? '';
        final digits = raw.replaceAll(RegExp(r'\D'), '');
        if (digits.length >= 4) {
          _otpCallback?.call(digits.substring(0, 4));
        }
      }
    });
    try {
      await _channel.invokeMethod<bool>('startSmsOtpListener');
    } catch (_) {
      // Unsupported platform or test environment — AutofillHints.oneTimeCode & manual entry still work
    }
  }

  /// Stops native SMS User Consent receiver cleanly when leaving OTP screen.
  static Future<void> stopSmsOtpListener() async {
    _otpCallback = null;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<bool>('stopSmsOtpListener');
    } catch (_) {}
  }
}
