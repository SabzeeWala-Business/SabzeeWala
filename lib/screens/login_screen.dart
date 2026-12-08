import 'dart:convert';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sendotp_flutter_sdk/sendotp_flutter_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/app_env.dart';
import '../services/auth_assist_service.dart';

class _IndianPhoneInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final String oldDigits = oldValue.text.replaceAll(RegExp(r'\D'), '');
    String digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (oldDigits.length == 10 && digits.length == 11) {
      return oldValue; // Ignore stray 11th keystroke rather than shifting off the first digit
    }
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
    _phoneFocusNode.addListener(_onPhoneFocusChanged);
    try {
      // Initialize the MSG91 SendOTP Widget configuration
      OTPWidget.initializeWidget(msg91WidgetId, msg91AuthToken);
    } catch (e) {
      print("MSG91 SDK Initialization Error: $e");
    }
  }

  void _onPhoneFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _phoneFocusNode.removeListener(_onPhoneFocusChanged);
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
              final String cachedReqId = cached['verificationId']?.toString() ?? '';
              print("Reusing active OTP session from cache: $cachedReqId");

              // Verify retry succeeded before treating cached session as active
              try {
                final retryData = {
                  'reqId': cachedReqId,
                  'retryChannel': 11 // SMS retry channel
                };
                final retryRes = await OTPWidget.retryOTP(retryData);
                print("MSG91 retryOTP during session reuse response: $retryRes");
                final rType = retryRes?['type']?.toString().toLowerCase() ?? '';
                final rStatus = retryRes?['status']?.toString().toLowerCase() ?? '';
                final rMsg = retryRes?['message']?.toString().toLowerCase() ?? '';
                if (cachedReqId.isNotEmpty &&
                    rType != 'error' &&
                    rStatus != 'error' &&
                    !rMsg.contains('fail') &&
                    !rMsg.contains('limit')) {
                  reqId = cachedReqId;
                  isSuccess = true;
                }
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

    final double keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
    final bool isKeyboardOpen = keyboardBottom > 0;
    // Shift card upward only enough to keep mobile input + Continue clear of keyboard
    final double effectiveKeyboardLift =
        keyboardBottom > 0 ? (keyboardBottom - 96.0).clamp(0.0, keyboardBottom) : 0.0;

    return PopScope(
      canPop: !isKeyboardOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && isKeyboardOpen) {
          FocusManager.instance.primaryFocus?.unfocus();
          SystemChannels.textInput.invokeMethod('TextInput.hide');
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFFDFEF0),
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: Image.asset(
                  'assets/images/login_screen_bg.jpg',
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
            SafeArea(
              child: AnimatedPadding(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                padding: EdgeInsets.only(bottom: effectiveKeyboardLift),
                child: Form(
                  key: _formKey,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final double bottomOffset =
                          (constraints.maxHeight * 0.035).clamp(12.0, 28.0);
                      final double cardWidth =
                          (constraints.maxWidth * 0.90).clamp(296.0, 400.0);
                    return SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(16, 10, 16, bottomOffset),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 10 - bottomOffset)
                            .clamp(0.0, double.infinity),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 28),
                            child: SizedBox(
                              width: cardWidth,
                              child: Stack(
                                clipBehavior: Clip.none,
                                alignment: Alignment.topCenter,
                                children: [
                                  // Main Frosted-Glass Transparent White Rounded Card
                                  Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(24),
                                      border: Border.all(
                                        color: const Color(0xFF97C93D)
                                            .withValues(alpha: 0.82),
                                        width: 1.3,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.12),
                                          blurRadius: 20,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(23),
                                      child: BackdropFilter(
                                        filter: ImageFilter.blur(
                                          sigmaX: 12,
                                          sigmaY: 12,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            36,
                                            16,
                                            14,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                Colors.white
                                                    .withValues(alpha: 0.78),
                                                Colors.white
                                                    .withValues(alpha: 0.64),
                                              ],
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                            ),
                                          ),
                                          child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text(
                                          'Welcome to',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF1F241F),
                                            height: 1.15,
                                          ),
                                        ),
                                        const Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: 'Sabzee',
                                                style: TextStyle(
                                                  fontSize: 25.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF0B6B26),
                                                  letterSpacing: -0.7,
                                                ),
                                              ),
                                              TextSpan(
                                                text: 'Wala',
                                                style: TextStyle(
                                                  fontSize: 25.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF6DBE10),
                                                  letterSpacing: -0.7,
                                                ),
                                              ),
                                            ],
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 2),
                                        const Text(
                                          'Fresh Fruits & Veggies',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF222922),
                                            height: 1.2,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        const Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.arrow_forward_rounded,
                                              size: 13,
                                              color: Color(0xFF4CA81D),
                                            ),
                                            SizedBox(width: 5),
                                            Flexible(
                                              child: Text(
                                                'Delivered Every Morning',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFF222922),
                                                ),
                                              ),
                                            ),
                                            SizedBox(width: 5),
                                            Icon(
                                              Icons.arrow_back_rounded,
                                              size: 13,
                                              color: Color(0xFF4CA81D),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 11),

                                        // Mobile Number Input Row (Indian Flag + +91 + Arrow + Divider + Input)
                                        AutofillGroup(
                                          child: Container(
                                            height: 54,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.white
                                                  .withValues(alpha: 0.94),
                                              borderRadius:
                                                  BorderRadius.circular(15),
                                              border: Border.all(
                                                color: _phoneFocusNode.hasFocus ||
                                                        isValidNumber
                                                    ? const Color(0xFF439E1A)
                                                    : const Color(0xFF97C93D),
                                                width: _phoneFocusNode.hasFocus
                                                    ? 1.8
                                                    : 1.3,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.05),
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  onTap: () =>
                                                      _showPhoneNumberSuggestions(
                                                    manualTrigger: true,
                                                  ),
                                                  child: const Padding(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                      vertical: 6,
                                                      horizontal: 2,
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        _IndiaFlagIcon(),
                                                        SizedBox(width: 7),
                                                        Text(
                                                          '+91',
                                                          style: TextStyle(
                                                            fontSize: 15.5,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color: Color(
                                                                0xFF1E241E),
                                                          ),
                                                        ),
                                                        SizedBox(width: 2),
                                                        Icon(
                                                          Icons
                                                              .keyboard_arrow_down_rounded,
                                                          size: 18,
                                                          color:
                                                              Color(0xFF2E8B22),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                Container(
                                                  height: 24,
                                                  width: 1.0,
                                                  margin: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 10,
                                                  ),
                                                  color:
                                                      const Color(0xFFD0D8D0),
                                                ),
                                                Expanded(
                                                  child: TextFormField(
                                                    controller:
                                                        _phoneController,
                                                    focusNode: _phoneFocusNode,
                                                    keyboardType:
                                                        TextInputType.phone,
                                                    textInputAction:
                                                        TextInputAction.done,
                                                    textAlignVertical:
                                                        TextAlignVertical
                                                            .center,
                                                    autofillHints: const [
                                                      AutofillHints
                                                          .telephoneNumberNational,
                                                      AutofillHints
                                                          .telephoneNumber,
                                                    ],
                                                    inputFormatters: [
                                                      _IndianPhoneInputFormatter(),
                                                    ],
                                                    onTap: () {
                                                      setState(() {});
                                                      _showPhoneNumberSuggestions();
                                                    },
                                                    onChanged: (_) =>
                                                        setState(() {}),
                                                    onFieldSubmitted: (_) {
                                                      if (_isFormValid &&
                                                          !_isLoading) {
                                                        _handleSendOtp();
                                                      }
                                                    },
                                                    style: const TextStyle(
                                                      fontSize: 18,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF1F241F),
                                                      letterSpacing: 0.9,
                                                      height: 1.2,
                                                    ),
                                                    scrollPadding:
                                                        const EdgeInsets.only(
                                                            bottom: 72),
                                                    decoration: InputDecoration(
                                                      hintText:
                                                          'Enter mobile number',
                                                      hintStyle: TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color: Colors
                                                            .grey.shade500,
                                                        letterSpacing: 0.1,
                                                      ),
                                                      isCollapsed: true,
                                                      counterText: '',
                                                      errorStyle:
                                                          const TextStyle(
                                                        fontSize: 0,
                                                        height: 0,
                                                      ),
                                                      border: InputBorder.none,
                                                      enabledBorder:
                                                          InputBorder.none,
                                                      focusedBorder:
                                                          InputBorder.none,
                                                      contentPadding:
                                                          const EdgeInsets
                                                              .symmetric(
                                                        vertical: 12,
                                                      ),
                                                    ),
                                                    validator: (value) {
                                                      if (value == null ||
                                                          value.isEmpty) {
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
                                                    constraints:
                                                        const BoxConstraints(
                                                      minWidth: 26,
                                                      minHeight: 26,
                                                    ),
                                                    icon: Icon(
                                                      Icons.close_rounded,
                                                      size: 16,
                                                      color:
                                                          Colors.grey.shade500,
                                                    ),
                                                    onPressed: () {
                                                      setState(() {
                                                        _phoneController
                                                            .clear();
                                                      });
                                                      _phoneFocusNode
                                                          .requestFocus();
                                                    },
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),

                                        const SizedBox(height: 10),

                                        // Full-Width Green Gradient Continue Button
                                        Material(
                                          color: Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(22),
                                          child: InkWell(
                                            borderRadius:
                                                BorderRadius.circular(22),
                                            onTap: _isLoading
                                                ? null
                                                : () {
                                                    if (_isFormValid) {
                                                      _handleSendOtp();
                                                    } else {
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(
                                                        const SnackBar(
                                                          content: Text(
                                                            'Please enter a valid 10-digit mobile number',
                                                          ),
                                                          backgroundColor:
                                                              Colors.redAccent,
                                                        ),
                                                      );
                                                    }
                                                  },
                                            child: Ink(
                                              height: 48,
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  colors: isValidNumber
                                                      ? const [
                                                          Color(0xFF339215),
                                                          Color(0xFF66B91D),
                                                        ]
                                                      : const [
                                                          Color(0xFF429C1A),
                                                          Color(0xFF6DBB24),
                                                        ],
                                                  begin: Alignment.centerLeft,
                                                  end: Alignment.centerRight,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: const Color(
                                                            0xFF3E9C18)
                                                        .withValues(alpha: 0.25),
                                                    blurRadius: 8,
                                                    offset: const Offset(0, 3),
                                                  ),
                                                ],
                                              ),
                                              child: _isLoading
                                                  ? const Center(
                                                      child: SizedBox(
                                                        width: 20,
                                                        height: 20,
                                                        child:
                                                            CircularProgressIndicator(
                                                          color: Colors.white,
                                                          strokeWidth: 2.2,
                                                        ),
                                                      ),
                                                    )
                                                  : Stack(
                                                      alignment:
                                                          Alignment.center,
                                                      children: [
                                                        const Text(
                                                          'Continue',
                                                          style: TextStyle(
                                                            fontSize: 15,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: Colors.white,
                                                            letterSpacing: 0.2,
                                                          ),
                                                        ),
                                                        Positioned(
                                                          right: 10,
                                                          child: Container(
                                                            width: 24,
                                                            height: 24,
                                                            decoration:
                                                                BoxDecoration(
                                                              shape: BoxShape
                                                                  .circle,
                                                              border:
                                                                  Border.all(
                                                                color: Colors
                                                                    .white
                                                                    .withValues(
                                                                        alpha:
                                                                            0.9),
                                                                width: 1.4,
                                                              ),
                                                            ),
                                                            child: const Icon(
                                                              Icons
                                                                  .arrow_forward_rounded,
                                                              color:
                                                                  Colors.white,
                                                              size: 14,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                            ),
                                          ),
                                        ),

                                        const SizedBox(height: 8),

                                        // Lock Icon + Secure login copy
                                        const Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.lock_rounded,
                                              size: 12.5,
                                              color: Color(0xFF2B7D2B),
                                            ),
                                            SizedBox(width: 5),
                                            Flexible(
                                              child: Text(
                                                'Secure login with OTP verification',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w500,
                                                  color: Color(0xFF2E332E),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),

                                        const SizedBox(height: 10),

                                        // Side-by-Side Feature Cards
                                        const Row(
                                          children: [
                                            Expanded(
                                              child: _FeaturePromoCard(
                                                title: 'Farm Fresh Daily',
                                                subtitle: 'Handpicked for you',
                                                illustration:
                                                    _VeggieBasketMiniGraphic(),
                                              ),
                                            ),
                                            SizedBox(width: 7),
                                            Expanded(
                                              child: _FeaturePromoCard(
                                                title: 'Morning Delivery',
                                                subtitle:
                                                    'Fresh at your doorstep',
                                                illustration:
                                                    _DeliveryScooterMiniGraphic(),
                                              ),
                                            ),
                                          ],
                                        ),

                                        const SizedBox(height: 9),

                                        // Terms of Service Footer
                                        GestureDetector(
                                          onTap: () async {
                                            final uri = Uri.parse(
                                                'https://sabzeeewala.netlify.app/privacy-policy');
                                            try {
                                              await launchUrl(uri,
                                                  mode: LaunchMode.externalApplication);
                                            } catch (_) {}
                                          },
                                          child: const Text.rich(
                                            TextSpan(
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: Color(0xFF2B312B),
                                                fontWeight: FontWeight.w500,
                                              ),
                                              children: [
                                                TextSpan(
                                                  text:
                                                      'By continuing, you agree to our ',
                                                ),
                                                TextSpan(
                                                  text: 'Terms of Service',
                                                  style: TextStyle(
                                                    color: Color(0xFF248424),
                                                    fontWeight: FontWeight.w600,
                                                    decoration:
                                                        TextDecoration.underline,
                                                    decorationColor:
                                                        Color(0xFF248424),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            textAlign: TextAlign.center,
                                          ),
                                        ),
                                        ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Overlapping Top Center Green Circular Basket Icon
                                  Positioned(
                                    top: -28,
                                    child: Container(
                                      width: 56,
                                      height: 56,
                                      padding: const EdgeInsets.all(3.5),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: const Color(0xFF8EC83C),
                                          width: 1.4,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black
                                                .withValues(alpha: 0.12),
                                            blurRadius: 10,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                      child: Container(
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: LinearGradient(
                                            colors: [
                                              Color(0xFF268216),
                                              Color(0xFF4CA81D),
                                            ],
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                          ),
                                        ),
                                        child: Center(
                                          child: CustomPaint(
                                            size: const Size(26, 26),
                                            painter:
                                                _TopVeggieBasketBadgePainter(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _IndiaFlagIcon extends StatelessWidget {
  const _IndiaFlagIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 15,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2.5),
        border: Border.all(color: const Color(0xFFD6DDD6), width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(child: Container(color: const Color(0xFFFF9933))),
          Expanded(
            child: Container(
              color: Colors.white,
              alignment: Alignment.center,
              child: Container(
                width: 4.2,
                height: 4.2,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF000080),
                    width: 0.9,
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: Container(color: const Color(0xFF138808))),
        ],
      ),
    );
  }
}

class _FeaturePromoCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget illustration;

  const _FeaturePromoCard({
    required this.title,
    required this.subtitle,
    required this.illustration,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF6FCEB).withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: const Color(0xFFC5E38A).withValues(alpha: 0.90),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          illustration,
          const SizedBox(width: 5),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1C6B20),
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF2E352E),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VeggieBasketMiniGraphic extends StatelessWidget {
  const _VeggieBasketMiniGraphic();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 26,
      height: 22,
      child: CustomPaint(painter: _VeggieBasketFeaturePainter()),
    );
  }
}

class _DeliveryScooterMiniGraphic extends StatelessWidget {
  const _DeliveryScooterMiniGraphic();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 22,
      child: CustomPaint(painter: _DeliveryScooterFeaturePainter()),
    );
  }
}

class _TopVeggieBasketBadgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final whiteFill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final greenCut = Paint()
      ..color = const Color(0xFF34941A)
      ..style = PaintingStyle.fill;

    // 3 veggies poking above the basket
    canvas.drawCircle(
      Offset(size.width * 0.28, size.height * 0.34),
      size.width * 0.13,
      whiteFill,
    );
    canvas.drawCircle(
      Offset(size.width * 0.50, size.height * 0.26),
      size.width * 0.15,
      whiteFill,
    );
    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.34),
      size.width * 0.13,
      whiteFill,
    );

    // Basket rim
    final rimRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * 0.10,
        size.height * 0.42,
        size.width * 0.80,
        size.height * 0.14,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(rimRect, whiteFill);

    // Basket body trapezoid
    final bodyPath = Path()
      ..moveTo(size.width * 0.15, size.height * 0.54)
      ..lineTo(size.width * 0.85, size.height * 0.54)
      ..lineTo(size.width * 0.75, size.height * 0.88)
      ..lineTo(size.width * 0.25, size.height * 0.88)
      ..close();
    canvas.drawPath(bodyPath, whiteFill);

    // 3 vertical basket cutouts
    for (final xFactor in [0.34, 0.50, 0.66]) {
      final slot = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * xFactor, size.height * 0.71),
          width: size.width * 0.08,
          height: size.height * 0.18,
        ),
        const Radius.circular(3),
      );
      canvas.drawRRect(slot, greenCut);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _VeggieBasketFeaturePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Leafy greens behind
    final leafPaint = Paint()..color = const Color(0xFF2E8B22);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.52, size.height * 0.28),
        width: size.width * 0.34,
        height: size.height * 0.42,
      ),
      leafPaint,
    );
    canvas.drawCircle(
      Offset(size.width * 0.30, size.height * 0.42),
      size.width * 0.15,
      Paint()..color = const Color(0xFFE53935),
    );
    canvas.drawCircle(
      Offset(size.width * 0.70, size.height * 0.42),
      size.width * 0.15,
      Paint()..color = const Color(0xFFFBC02D),
    );

    // Woven brown basket
    final basketRim = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * 0.08,
        size.height * 0.46,
        size.width * 0.84,
        size.height * 0.14,
      ),
      const Radius.circular(3),
    );
    canvas.drawRRect(basketRim, Paint()..color = const Color(0xFF8D5524));

    final basketBody = Path()
      ..moveTo(size.width * 0.14, size.height * 0.58)
      ..lineTo(size.width * 0.86, size.height * 0.58)
      ..lineTo(size.width * 0.76, size.height * 0.94)
      ..lineTo(size.width * 0.24, size.height * 0.94)
      ..close();
    canvas.drawPath(basketBody, Paint()..color = const Color(0xFFA66B36));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _DeliveryScooterFeaturePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final wheelPaint = Paint()..color = const Color(0xFF263238);
    final rimPaint = Paint()..color = Colors.white;
    final scooterGreen = Paint()..color = const Color(0xFF47AD1D);
    final cratePaint = Paint()..color = const Color(0xFFB37B44);

    // Rear crate + greens
    canvas.drawCircle(
      Offset(size.width * 0.24, size.height * 0.24),
      size.width * 0.12,
      Paint()..color = const Color(0xFF2E8B22),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width * 0.10,
          size.height * 0.24,
          size.width * 0.28,
          size.height * 0.24,
        ),
        const Radius.circular(2.5),
      ),
      cratePaint,
    );

    // Scooter body
    final body = Path()
      ..moveTo(size.width * 0.12, size.height * 0.62)
      ..lineTo(size.width * 0.46, size.height * 0.62)
      ..lineTo(size.width * 0.62, size.height * 0.36)
      ..lineTo(size.width * 0.76, size.height * 0.36)
      ..lineTo(size.width * 0.84, size.height * 0.70)
      ..lineTo(size.width * 0.16, size.height * 0.70)
      ..close();
    canvas.drawPath(body, scooterGreen);

    // Handlebar mirror
    canvas.drawCircle(
      Offset(size.width * 0.68, size.height * 0.20),
      size.width * 0.08,
      scooterGreen,
    );

    // Wheels
    for (final cx in [0.24, 0.76]) {
      final center = Offset(size.width * cx, size.height * 0.78);
      canvas.drawCircle(center, size.width * 0.14, wheelPaint);
      canvas.drawCircle(center, size.width * 0.06, rimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
