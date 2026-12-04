import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sendotp_flutter_sdk/sendotp_flutter_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/colors.dart';
import '../constants/app_env.dart';
import '../services/auth_assist_service.dart';

class _IndianPhoneInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    String digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) {
      digits = digits.substring(digits.length - 10);
    }
    return TextEditingValue(
      text: digits,
      selection: TextSelection.collapsed(offset: digits.length),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final FocusNode _phoneFocusNode = FocusNode();
  final _formKey = GlobalKey<FormState>();
  bool _isLoading = false;
  bool _hasRequestedPhoneHint = false;
  bool _isRequestingPhoneHint = false;

  // Loaded securely from environment / AppEnv
  static const String msg91WidgetId = AppEnv.msg91WidgetId;
  static const String msg91AuthToken = AppEnv.msg91AuthToken;

  @override
  void initState() {
    super.initState();
    try {
      // Initialize the MSG91 SendOTP Widget configuration
      OTPWidget.initializeWidget(msg91WidgetId, msg91AuthToken);
    } catch (e) {
      print("MSG91 SDK Initialization Error: $e");
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _phoneFocusNode.dispose();
    super.dispose();
  }

  Future<void> _showPhoneNumberSuggestions({bool manualTrigger = false}) async {
    if (_isRequestingPhoneHint) return;
    if (!manualTrigger && (_hasRequestedPhoneHint || _phoneController.text.isNotEmpty)) {
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;

    _hasRequestedPhoneHint = true;
    _isRequestingPhoneHint = true;
    try {
      final suggested = await AuthAssistService.requestPhoneNumberHint();
      if (!mounted) return;
      if (suggested != null && suggested.length == 10) {
        // Populate input only after explicit user selection in the OS picker; never auto-submit.
        setState(() {
          _phoneController.value = TextEditingValue(
            text: suggested,
            selection: TextSelection.collapsed(offset: suggested.length),
          );
        });
      } else if (_phoneController.text.isEmpty) {
        _phoneFocusNode.requestFocus();
      }
    } finally {
      _isRequestingPhoneHint = false;
    }
  }

  bool get _isFormValid {
    final phone = _phoneController.text.trim();
    return phone.length == 10;
  }

  void _handleSendOtp() async {
    if (_formKey.currentState!.validate()) {
      setState(() {
        _isLoading = true;
      });
      final name = "User Name";
      final phone = _phoneController.text.trim();

      String reqId = 'mock_verification_id';
      bool isSuccess = false;
      String errorMessage = '';

      // Call MSG91 to send OTP
      try {
        // Formatted number with country code e.g. 919876543210 (without +)
        final String identifier = '91$phone'; 
        final data = {'identifier': identifier};
        
        final response = await OTPWidget.sendOTP(data);
        print("MSG91 sendOTP response: $response");

        if (response != null) {
          final type = response['type']?.toString().toLowerCase();
          final status = response['status']?.toString().toLowerCase();
          final message = response['message']?.toString();
          
          if (type == 'success' || status == 'success') {
            reqId = message ?? '';
            isSuccess = true;
          } else if (response.containsKey('reqId')) {
            reqId = response['reqId'].toString();
            isSuccess = true;
          } else if (response.containsKey('requestID')) {
            reqId = response['requestID'].toString();
            isSuccess = true;
          } else if (type == 'error') {
            errorMessage = message ?? '';
          }
        }
      } catch (e) {
        print("MSG91 sendOTP Exception: $e.");
      }

      // Fallback: If sendOTP failed, check if we have a valid active cached session we can reuse & retry
      if (!isSuccess) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final cachedStr = prefs.getString('otp_session_$phone');
          if (cachedStr != null) {
            final cached = json.decode(cachedStr);
            final int timestamp = cached['timestamp'] ?? 0;
            final int now = DateTime.now().millisecondsSinceEpoch;
            // 5 minutes (300,000 milliseconds) validity limit
            if (now - timestamp < 300000) {
              reqId = cached['verificationId'];
              isSuccess = true;
              print("Reusing active OTP session from cache: $reqId");
              
              // Trigger a retry using the reused reqId to ensure user gets a fresh SMS/OTP!
              try {
                final retryData = {
                  'reqId': reqId,
                  'retryChannel': 11 // SMS retry channel
                };
                final retryRes = await OTPWidget.retryOTP(retryData);
                print("MSG91 retryOTP during session reuse response: $retryRes");
              } catch (retryErr) {
                print("MSG91 retryOTP during session reuse failed: $retryErr");
              }
            }
          }
        } catch (e) {
          print("Error reading/handling cached OTP session: $e");
        }
      }

      // Fallback for demo/mock accounts (or if everything failed but we want to allow mock login)
      if (!isSuccess && (phone == '9876543210' || phone == '9876543211')) {
        reqId = 'mock_verification_id';
        isSuccess = true;
      }

      if (isSuccess) {
        // Cache the session if it's a real session
        if (reqId != 'mock_verification_id') {
          try {
            final prefs = await SharedPreferences.getInstance();
            final cachedData = {
              'verificationId': reqId,
              'timestamp': DateTime.now().millisecondsSinceEpoch,
            };
            await prefs.setString('otp_session_$phone', json.encode(cachedData));
            print("Saved OTP session to cache for $phone: $reqId");
          } catch (e) {
            print("Error saving OTP session to cache: $e");
          }
        }

        if (mounted) {
          setState(() {
            _isLoading = false;
          });
          Navigator.pushNamed(
            context,
            '/otp',
            arguments: {
              'phone': phone,
              'name': name,
              'verificationId': reqId,
            },
          );
        }
      } else {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(errorMessage.isNotEmpty ? errorMessage : "Failed to send OTP. Please try again later."),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool hasDigits = _phoneController.text.isNotEmpty;
    final bool isValidNumber = _isFormValid;

    return Scaffold(
      backgroundColor: Colors.white,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Curved Veggies Header matching Brand & OTP Screen
              Stack(
                clipBehavior: Clip.none,
                children: [
                  SizedBox(
                    height: (MediaQuery.of(context).size.height * 0.27).clamp(150.0, 240.0),
                    width: double.infinity,
                    child: Image.asset(
                      'assets/images/login_veggies_header.png',
                      fit: BoxFit.cover,
                      alignment: Alignment.bottomCenter,
                    ),
                  ),
                  Positioned(
                    bottom: -30,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.10),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.all(5),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Color(0xFF2E7D32),
                            shape: BoxShape.circle,
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              'assets/images/SabzeeWala icon.png',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(
                                Icons.eco_rounded,
                                color: Colors.white,
                                size: 30,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 42),

              // 2. Responsive Sign-In Form Content
              Expanded(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'India\'s Fresh Sabzee App',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1B5E20),
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Log in or sign up with your 10-digit mobile number',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppColors.textLight,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 24),

                          // Centered, well-proportioned mobile number entry box
                          AutofillGroup(
                            child: Container(
                              height: 58,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF9FCF9),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: _phoneFocusNode.hasFocus || isValidNumber
                                      ? AppColors.primary
                                      : const Color(0xFFDCE7DC),
                                  width: _phoneFocusNode.hasFocus ? 1.7 : 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.primary.withValues(alpha: 0.04),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFFE4ECE4),
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '🇮🇳',
                                          style: TextStyle(fontSize: 16),
                                        ),
                                        SizedBox(width: 5),
                                        Text(
                                          '+91',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.textDark,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    height: 26,
                                    width: 1.2,
                                    margin: const EdgeInsets.symmetric(horizontal: 12),
                                    color: const Color(0xFFD8E3D8),
                                  ),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _phoneController,
                                      focusNode: _phoneFocusNode,
                                      keyboardType: TextInputType.phone,
                                      textInputAction: TextInputAction.done,
                                      textAlignVertical: TextAlignVertical.center,
                                      autofillHints: const [
                                        AutofillHints.telephoneNumberNational,
                                        AutofillHints.telephoneNumber,
                                      ],
                                      inputFormatters: [
                                        _IndianPhoneInputFormatter(),
                                      ],
                                      onTap: () {
                                        setState(() {});
                                        _showPhoneNumberSuggestions();
                                      },
                                      onChanged: (_) => setState(() {}),
                                      onFieldSubmitted: (_) {
                                        if (_isFormValid && !_isLoading) {
                                          _handleSendOtp();
                                        }
                                      },
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textDark,
                                        letterSpacing: 1.2,
                                        height: 1.2,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: 'Enter mobile number',
                                        hintStyle: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.grey.shade400,
                                          letterSpacing: 0.2,
                                        ),
                                        isDense: true,
                                        counterText: '',
                                        errorStyle: const TextStyle(
                                          fontSize: 0,
                                          height: 0,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        contentPadding:
                                            const EdgeInsets.symmetric(vertical: 12),
                                      ),
                                      validator: (value) {
                                        if (value == null || value.isEmpty) {
                                          return 'Required';
                                        }
                                        if (value.length != 10) {
                                          return 'Invalid';
                                        }
                                        return null;
                                      },
                                    ),
                                  ),
                                  if (hasDigits)
                                    IconButton(
                                      tooltip: 'Clear number',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: Colors.grey.shade500,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _phoneController.clear();
                                        });
                                        _phoneFocusNode.requestFocus();
                                      },
                                    )
                                  else if (defaultTargetPlatform == TargetPlatform.android)
                                    IconButton(
                                      tooltip: 'Choose device number',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 34,
                                        minHeight: 34,
                                      ),
                                      icon: const Icon(
                                        Icons.sim_card_outlined,
                                        size: 20,
                                        color: AppColors.primary,
                                      ),
                                      onPressed: () => _showPhoneNumberSuggestions(
                                        manualTrigger: true,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),

                          if (defaultTargetPlatform == TargetPlatform.android && !hasDigits) ...[
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.center,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => _showPhoneNumberSuggestions(
                                  manualTrigger: true,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryLight,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: AppColors.primary.withValues(alpha: 0.25),
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.phone_android_rounded,
                                        size: 14,
                                        color: AppColors.primary,
                                      ),
                                      SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'Suggest mobile number from device',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.primary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],

                          const SizedBox(height: 20),

                          // Prominent Continue Button
                          ElevatedButton(
                            onPressed: _isLoading
                                ? null
                                : () {
                                    if (_isFormValid) {
                                      _handleSendOtp();
                                    } else {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Please enter a valid 10-digit mobile number',
                                          ),
                                          backgroundColor: Colors.redAccent,
                                        ),
                                      );
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isValidNumber
                                  ? AppColors.primary
                                  : const Color(0xFF9AC59C),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(54),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.3,
                                    ),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        'Continue',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Icon(Icons.arrow_forward_rounded, size: 19),
                                    ],
                                  ),
                          ),
                          const SizedBox(height: 18),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.verified_user_outlined,
                                size: 14,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Fast & secure OTP login • Delivery in 14 mins',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.grey.shade600,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
