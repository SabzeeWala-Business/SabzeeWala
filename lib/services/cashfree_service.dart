import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpaymentgateway/cfpaymentgatewayservice.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfsession/cfsession.dart';
import 'package:flutter_cashfree_pg_sdk/api/cftheme/cftheme.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfwebcheckoutpayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfupipayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfupi.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfexceptions.dart';
import 'package:flutter_cashfree_pg_sdk/api/cferrorresponse/cferrorresponse.dart';
import '../constants/app_env.dart';

typedef PaymentSuccessCallback = void Function(String orderId);
typedef PaymentFailureCallback = void Function(String message, String? orderId);

enum PaymentVerificationStatus {
  paid,
  pending,
  cancelled,
  failed,
  expired,
}

class OrderPaymentVerificationResult {
  final PaymentVerificationStatus status;
  final bool isPaid;
  final String rawGatewayStatus;
  final double? verifiedAmount;
  final String message;
  final bool isTransientError;
  final int? paymentsCount;

  const OrderPaymentVerificationResult({
    required this.status,
    required this.isPaid,
    required this.rawGatewayStatus,
    this.verifiedAmount,
    required this.message,
    this.isTransientError = false,
    this.paymentsCount,
  });
}

class CashfreeService {
  static final CashfreeService _instance = CashfreeService._internal();
  factory CashfreeService() => _instance;
  CashfreeService._internal();

  final CFPaymentGatewayService _cfPaymentGatewayService =
      CFPaymentGatewayService();

  bool _initialized = false;
  PaymentSuccessCallback? _onSuccess;
  PaymentFailureCallback? _onFailure;
  String? _activeOrderId;
  String? _activePaymentSessionId;
  CFEnvironment? _activeEnvironment;
  bool _hostedFallbackTriggeredForOrder = false;
  String? _lastErrorCode;
  String? _lastErrorMessage;
  CFSession? _lastSession;

  String? get lastErrorCode => _lastErrorCode;
  String? get lastErrorMessage => _lastErrorMessage;
  bool get launchedHostedFallback => _hostedFallbackTriggeredForOrder;

  @visibleForTesting
  http.Client? testHttpClient;

  @visibleForTesting
  Future<bool> Function(Uri uri)? testLaunchUrlHandler;

  @visibleForTesting
  Duration? testVerifyRetryDelay;

  @visibleForTesting
  Future<void> Function({
    required String orderId,
    required String paymentSessionId,
    required CFEnvironment environment,
    required String paymentMethod,
    String? upiAppPackage,
    required PaymentSuccessCallback onSuccess,
    required PaymentFailureCallback onFailure,
  })? testStartCheckoutHandler;

  @visibleForTesting
  Future<Map<String, dynamic>> Function({
    required String orderId,
    required double orderAmount,
    required String customerPhone,
    String? customerName,
    String? customerEmail,
  })? testCreateOrderSessionHandler;

  /// Always use PRODUCTION for Play Store builds
  static bool useProduction = true;

  /// Your LIVE / PRODUCTION Credentials loaded from AppEnv (.env)
  static String liveAppId = AppEnv.cashfreeLiveAppId;
  static String liveSecretKey = AppEnv.cashfreeLiveSecretKey;

  /// SANDBOX Credentials for testing loaded from AppEnv (.env)
  static String sandboxAppId = AppEnv.cashfreeSandboxAppId;
  static String sandboxSecretKey = AppEnv.cashfreeSandboxSecretKey;

  /// Production backend API URL from AppEnv (.env)
  String backendBaseUrl = AppEnv.backendApiUrl.isNotEmpty ? AppEnv.backendApiUrl : 'https://sabzeewala.onrender.com';

  void init() {
    if (_initialized) return;
    try {
      _cfPaymentGatewayService.setCallback(
        _verifyPaymentCallback,
        _onErrorCallback,
      );
      _initialized = true;
      debugPrint('[Cashfree] Service initialized with callbacks.');
    } catch (e) {
      debugPrint('[Cashfree Init Error]: $e');
    }
  }

  void _verifyPaymentCallback(String orderId) {
    debugPrint('[Cashfree] Payment verified for Order ID: $orderId');
    _onSuccess?.call(orderId);
  }

  Future<bool> _launchHostedWebCheckout({
    required String orderId,
    required String paymentSessionId,
    required CFEnvironment environment,
  }) async {
    final String activeBackend = (cloudBackendUrl ?? backendBaseUrl).replaceAll(RegExp(r'/+$'), '');
    if (activeBackend.isEmpty || orderId.isEmpty || paymentSessionId.isEmpty) {
      return false;
    }
    final String mode = environment == CFEnvironment.SANDBOX ? 'SANDBOX' : 'PRODUCTION';
    final Uri uri = Uri.parse('$activeBackend/api/cashfree/checkout').replace(
      queryParameters: {
        'session_id': paymentSessionId,
        'order_id': orderId,
        'mode': mode,
      },
    );
    try {
      if (testLaunchUrlHandler != null) {
        return await testLaunchUrlHandler!(uri);
      }
      final launchedInApp = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
      if (launchedInApp) return true;
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[Cashfree Hosted Fallback Error]: $e');
      return false;
    }
  }

  void _onErrorCallback(CFErrorResponse errorResponse, String orderId) async {
    final String? code = errorResponse.getCode();
    final String? message = errorResponse.getMessage();
    debugPrint('[Cashfree Error]: Code: $code, Message: $message');

    // If sideloaded APK causes installer_package_not_approved, switch once to official Cashfree JS hosted checkout
    final bool isInstallerBlocked =
        code == 'installer_package_not_approved' ||
        (message ?? '').toLowerCase().contains('installer');
    if (isInstallerBlocked &&
        !_hostedFallbackTriggeredForOrder &&
        _activePaymentSessionId != null &&
        _activeEnvironment != null) {
      final String targetOrderId = orderId.isNotEmpty ? orderId : (_activeOrderId ?? '');
      if (targetOrderId.isNotEmpty) {
        _hostedFallbackTriggeredForOrder = true;
        _lastSession = null;
        debugPrint('[Cashfree] Installer check blocked native SDK ($code). Opening Hosted Web Checkout...');
        final opened = await _launchHostedWebCheckout(
          orderId: targetOrderId,
          paymentSessionId: _activePaymentSessionId!,
          environment: _activeEnvironment!,
        );
        if (opened) {
          return; // AppLifecycleState.resumed will verify payment status cleanly when Custom Tab returns
        }
      }
    }

    _lastErrorCode = code;
    _lastErrorMessage = message;
    _onFailure?.call(
      message ?? 'Payment failed or cancelled',
      orderId.isNotEmpty ? orderId : _activeOrderId,
    );
  }

  /// Cloud backend URL loaded securely from AppEnv
  String? cloudBackendUrl = AppEnv.backendApiUrl;

  Future<Map<String, String>> _buildAuthHeaders({bool jsonBody = false}) async {
    final headers = <String, String>{
      if (jsonBody) 'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('sabzee_auth_token')?.trim() ?? '';
      if (token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    } catch (_) {}
    return headers;
  }

  /// Request payment session from Sabzee backend or direct Cashfree fallback
  Future<Map<String, dynamic>> createOrderSession({
    required String orderId,
    required double orderAmount,
    required String customerPhone,
    String? customerName,
    String? customerEmail,
    String? customBackendUrl,
  }) async {
    if (testCreateOrderSessionHandler != null) {
      return testCreateOrderSessionHandler!(
        orderId: orderId,
        orderAmount: orderAmount,
        customerPhone: customerPhone,
        customerName: customerName,
        customerEmail: customerEmail,
      );
    }

    final String? activeBackend = customBackendUrl ?? cloudBackendUrl;

    // 1. If a live production cloud URL is provided (e.g. https://api.sabzeewala.com), use it:
    if (activeBackend != null &&
        activeBackend.startsWith('https://') &&
        !activeBackend.contains('localhost')) {
      try {
        final String url =
            '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/cashfree/create-order';
        final headers = await _buildAuthHeaders(jsonBody: true);
        final response = await http
            .post(
              Uri.parse(url),
              headers: headers,
              body: jsonEncode({
                'orderId': orderId,
                'orderAmount': orderAmount,
                'customerPhone': customerPhone,
                'customerName': customerName ?? 'Sabzee Customer',
                'customerEmail': customerEmail ?? 'customer@sabzeewala.com',
              }),
            )
            .timeout(const Duration(seconds: 20));

        final data = jsonDecode(response.body);
        if (response.statusCode == 200 && data['success'] == true) {
          final String fallbackEnv = (useProduction && liveAppId.isNotEmpty) ? 'PRODUCTION' : 'SANDBOX';
          return {
            'paymentSessionId': data['paymentSessionId'] as String,
            'orderId': (data['orderId'] ?? orderId) as String,
            'environment': (data['environment'] ?? fallbackEnv) as String,
          };
        }
      } catch (e) {
        debugPrint('[Cashfree] Cloud backend error: $e. Falling back to direct API.');
      }
    }

    // 2. Direct Cashfree Gateway Connection (Instant <300ms execution on ANY phone / network)
    final cleanPhone = customerPhone.replaceAll(RegExp(r'\D'), '');
    final phone10 = cleanPhone.length >= 10
        ? cleanPhone.substring(cleanPhone.length - 10)
        : '9999999999';

    final bool isLive = useProduction && liveAppId.isNotEmpty;
    final String activeAppId = isLive ? liveAppId : sandboxAppId;
    final String activeSecret = isLive ? liveSecretKey : sandboxSecretKey;

    if (activeAppId.isEmpty) {
      throw Exception('Cashfree App ID not configured.');
    }

    // Secret key is backend-only — never stored in the app.
    // If empty, retry backend with a longer timeout before giving up.
    if (activeSecret.isEmpty) {
      if (activeBackend != null && activeBackend.isNotEmpty) {
        try {
          final String url =
              '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/cashfree/create-order';
          final headers = await _buildAuthHeaders(jsonBody: true);
          final response = await http
              .post(
                Uri.parse(url),
                headers: headers,
                body: jsonEncode({
                  'orderId': orderId,
                  'orderAmount': orderAmount,
                  'customerPhone': customerPhone,
                  'customerName': customerName ?? 'Sabzee Customer',
                  'customerEmail': customerEmail ?? 'customer@sabzeewala.com',
                }),
              )
              .timeout(const Duration(seconds: 30));
          final data = jsonDecode(response.body);
          if (response.statusCode == 200 && data['success'] == true) {
            final String fallbackEnv = (useProduction && liveAppId.isNotEmpty) ? 'PRODUCTION' : 'SANDBOX';
            return {
              'paymentSessionId': data['paymentSessionId'] as String,
              'orderId': (data['orderId'] ?? orderId) as String,
              'environment': (data['environment'] ?? fallbackEnv) as String,
            };
          }
        } catch (_) {}
      }
      throw Exception(
        'Payment service is starting up, please wait a moment and try again.',
      );
    }

    final String targetUrl = isLive
        ? 'https://api.cashfree.com/pg/orders'
        : 'https://sandbox.cashfree.com/pg/orders';
    final String activeEnv = isLive ? 'PRODUCTION' : 'SANDBOX';

    debugPrint('[Cashfree] Creating session on $activeEnv ($targetUrl)...');

    final directResponse = await http
        .post(
          Uri.parse(targetUrl),
          headers: {
            'x-client-id': activeAppId,
            'x-client-secret': activeSecret,
            'x-api-version': '2023-08-01',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'order_id': orderId,
            'order_amount': double.parse(orderAmount.toStringAsFixed(2)),
            'order_currency': 'INR',
            'customer_details': {
              'customer_id': 'CUST_$phone10',
              'customer_phone': phone10,
              'customer_name': customerName ?? 'Customer',
              'customer_email': customerEmail ?? 'customer@sabzeewala.com',
            },
            'order_meta': {
              'return_url':
                  'https://sabzeewala.com/payment-status?order_id=$orderId',
            },
          }),
        )
        .timeout(const Duration(seconds: 8));

    final directData = jsonDecode(directResponse.body);
    if (directResponse.statusCode == 200 &&
        directData['payment_session_id'] != null) {
      debugPrint(
        '[Cashfree] Session created in milliseconds: ${directData['payment_session_id']} (Env: $activeEnv)',
      );
      return {
        'paymentSessionId': directData['payment_session_id'] as String,
        'orderId': (directData['order_id'] ?? orderId) as String,
        'environment': activeEnv,
      };
    } else {
      throw Exception(
        directData['message'] ?? 'Failed to create Cashfree payment session',
      );
    }
  }

  /// Request payment session for wallet top-up from Sabzee backend or direct Cashfree fallback
  Future<Map<String, dynamic>> createWalletTopupSession({
    required double orderAmount,
    required String customerPhone,
    String? customerName,
    String? customerEmail,
    String? customBackendUrl,
  }) async {
    if (orderAmount < 100) {
      throw Exception('Minimum wallet recharge amount is ₹100.');
    }
    final cleanPhone = customerPhone.replaceAll(RegExp(r'\D'), '');
    final phone10 = cleanPhone.length >= 10
        ? cleanPhone.substring(cleanPhone.length - 10)
        : '9999999999';
    final orderId = 'WLT_${DateTime.now().millisecondsSinceEpoch}_${(100 + (DateTime.now().microsecondsSinceEpoch % 900))}';

    final String activeBackend = customBackendUrl ?? cloudBackendUrl ?? backendBaseUrl;

    // 1. Attempt Backend API (/api/wallet/create-order)
    if (activeBackend.isNotEmpty) {
      try {
        final String url = '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/wallet/create-order';
        debugPrint('[Cashfree Wallet] Requesting session from backend: $url');
        final headers = await _buildAuthHeaders(jsonBody: true);
        final response = await http
            .post(
              Uri.parse(url),
              headers: headers,
              body: jsonEncode({
                'userId': customerPhone,
                'amount': orderAmount,
                'customerPhone': customerPhone,
                'customerName': customerName ?? 'Sabzee Customer',
                'customerEmail': customerEmail ?? 'customer@sabzeewala.com',
              }),
            )
            .timeout(const Duration(seconds: 30));

        final data = jsonDecode(response.body);
        if (response.statusCode == 200 && data['success'] == true) {
          debugPrint('[Cashfree Wallet] Backend session created: ${data['paymentSessionId']} (Env: ${data['environment']})');
          return {
            'paymentSessionId': data['paymentSessionId'] as String,
            'orderId': (data['orderId'] ?? orderId) as String,
            'environment': (data['environment'] ?? 'PRODUCTION') as String,
          };
        }
      } catch (e) {
        debugPrint('[Cashfree Wallet] Backend create-order error: $e. Falling back to direct Cashfree API.');
      }
    }

    // 2. Direct Cashfree Gateway Connection fallback
    return createOrderSession(
      orderId: orderId,
      orderAmount: orderAmount,
      customerPhone: phone10,
      customerName: customerName,
      customerEmail: customerEmail,
      customBackendUrl: customBackendUrl,
    );
  }

  /// Verify wallet payment with backend / Cashfree API (handles Render cold starts cleanly)
  Future<Map<String, dynamic>> verifyWalletPayment({
    required String orderId,
    required String userId,
    String? customBackendUrl,
    http.Client? httpClient,
    Duration retryDelay = const Duration(seconds: 2),
  }) async {
    final String activeBackend = customBackendUrl ?? cloudBackendUrl ?? backendBaseUrl;
    final client = httpClient ?? http.Client();
    final bool shouldCloseClient = httpClient == null;
    bool hadTransientBackendError = false;
    bool hadPermanentRejection = false;

    try {
      // 1. Try Backend verification endpoint (/api/wallet/verify-order) with cold-start retry
      if (activeBackend.isNotEmpty) {
        final String url = '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/wallet/verify-order';
        const int maxAttempts = 3;

        for (int attempt = 1; attempt <= maxAttempts; attempt++) {
          try {
            debugPrint('[Cashfree Wallet] Verifying order on backend (attempt $attempt/$maxAttempts): $url');
            final headers = await _buildAuthHeaders(jsonBody: true);
            final response = await client
                .post(
                  Uri.parse(url),
                  headers: headers,
                  body: jsonEncode({
                    'orderId': orderId,
                    'userId': userId,
                  }),
                )
                .timeout(const Duration(seconds: 25));

            Map<String, dynamic> data = {};
            try {
              final decoded = jsonDecode(response.body);
              if (decoded is Map<String, dynamic>) {
                data = decoded;
              }
            } catch (_) {}

            if (response.statusCode == 200 && data['success'] == true) {
              debugPrint('[Cashfree Wallet] Verified on backend! New balance: ${data['newBalance']}');
              return {
                'success': true,
                'amountAdded': (data['amountAdded'] as num?)?.toDouble() ?? 0.0,
                'newBalance': (data['newBalance'] as num?)?.toDouble(),
                'alreadyProcessed': data['alreadyProcessed'] == true,
                'message': data['message'] ?? 'Wallet credited successfully',
              };
            }

            if (response.statusCode == 400 && data['orderStatus'] != null) {
              final String orderStatus = data['orderStatus'].toString().toUpperCase();
              // ACTIVE means UPI settlement may still be propagating right after SDK callback
              if (orderStatus == 'ACTIVE' && attempt < maxAttempts) {
                hadTransientBackendError = true;
                if (retryDelay > Duration.zero) {
                  await Future.delayed(retryDelay);
                }
                continue;
              }
              return {
                'success': false,
                'orderStatus': orderStatus,
                'transientError': orderStatus == 'ACTIVE',
                'message': data['message'] ?? 'Payment was not completed.',
              };
            }

            if (response.statusCode >= 500 && attempt < maxAttempts) {
              hadTransientBackendError = true;
              if (retryDelay > Duration.zero) {
                await Future.delayed(retryDelay * attempt);
              }
              continue;
            }

            if (response.statusCode >= 500 || response.statusCode == 408 || response.statusCode == 429) {
              hadTransientBackendError = true;
            } else if (response.statusCode >= 400 && response.statusCode < 500) {
              hadPermanentRejection = true;
            }
            break;
          } catch (e) {
            hadTransientBackendError = true;
            debugPrint('[Cashfree Wallet] Backend verify attempt $attempt error: $e');
            if (attempt < maxAttempts && retryDelay > Duration.zero) {
              await Future.delayed(retryDelay * attempt);
            }
          }
        }
      }

      // 2. Direct Cashfree verification fallback (only if secret key is explicitly present)
      final bool isLive = useProduction && liveAppId.isNotEmpty;
      final String activeAppId = isLive ? liveAppId : sandboxAppId;
      final String activeSecret = isLive ? liveSecretKey : sandboxSecretKey;

      if (activeAppId.isNotEmpty && activeSecret.isNotEmpty) {
        try {
          final String targetUrl = isLive
              ? 'https://api.cashfree.com/pg/orders/$orderId'
              : 'https://sandbox.cashfree.com/pg/orders/$orderId';

          debugPrint('[Cashfree Wallet] Verifying directly with $targetUrl');
          final response = await client
              .get(
                Uri.parse(targetUrl),
                headers: {
                  'x-client-id': activeAppId,
                  'x-client-secret': activeSecret,
                  'x-api-version': '2023-08-01',
                },
              )
              .timeout(const Duration(seconds: 12));

          final data = jsonDecode(response.body);
          if (response.statusCode == 200 && data['order_status'] == 'PAID') {
            final double amt = (data['order_amount'] as num?)?.toDouble() ?? 0.0;
            return {
              'success': true,
              'amountAdded': amt,
              'isDirectVerified': true,
              'message': 'Payment verified directly with Cashfree',
            };
          }
        } catch (e) {
          hadTransientBackendError = true;
          debugPrint('[Cashfree Wallet] Direct verification error: $e');
        }
      }

      return {
        'success': false,
        'transientError': hadTransientBackendError || (!hadPermanentRejection && activeBackend.isNotEmpty),
        'message': 'Could not verify payment status with server yet. It will sync automatically.',
      };
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }

  /// Classifies a gateway status + optional payment attempt status + optional SDK hint strictly (PAID only when genuinely paid).
  static PaymentVerificationStatus classifyGatewayOutcome({
    required String gatewayOrderStatus,
    required bool gatewayIsPaid,
    String? latestPaymentStatus,
    String? sdkHintCode,
    String? sdkHintMessage,
    bool treatActiveAsCancelled = false,
  }) {
    final norm = gatewayOrderStatus.trim().toUpperCase();
    final payNorm = (latestPaymentStatus ?? '').trim().toUpperCase();

    if (norm == 'PAID' ||
        payNorm == 'SUCCESS' ||
        (gatewayIsPaid && (norm.isEmpty || norm == 'SUCCESS'))) {
      return PaymentVerificationStatus.paid;
    }
    if (norm == 'EXPIRED') {
      return PaymentVerificationStatus.expired;
    }
    if (norm == 'CANCELLED' || norm == 'CANCELED' || norm == 'USER_DROPPED' || norm == 'TERMINATED') {
      return PaymentVerificationStatus.cancelled;
    }
    if (norm == 'FAILED' || norm == 'FAILURE') {
      return PaymentVerificationStatus.failed;
    }

    if (payNorm == 'USER_DROPPED' ||
        payNorm == 'CANCELLED' ||
        payNorm == 'CANCELED' ||
        payNorm == 'VOID') {
      return PaymentVerificationStatus.cancelled;
    }
    if (payNorm == 'FAILED' || payNorm == 'FAILURE' || payNorm == 'FLAGGED') {
      return PaymentVerificationStatus.failed;
    }

    final hint = '${sdkHintCode ?? ''} ${sdkHintMessage ?? ''}'.toLowerCase();
    if (treatActiveAsCancelled ||
        hint.contains('cancel') ||
        hint.contains('dropped') ||
        hint.contains('abort') ||
        hint.contains('back')) {
      return PaymentVerificationStatus.cancelled;
    }
    if (hint.contains('fail') ||
        hint.contains('declin') ||
        hint.contains('insufficient') ||
        hint.contains('error') ||
        hint.contains('not_approved') ||
        hint.contains('installer') ||
        hint.contains('not_allowed') ||
        hint.contains('invalid') ||
        hint.contains('blocked') ||
        hint.contains('unauthor') ||
        hint.contains('forbidden')) {
      return PaymentVerificationStatus.failed;
    }

    return PaymentVerificationStatus.pending;
  }

  /// Authoritative server-side order payment verification for checkout orders (`GET /api/cashfree/order-status/:orderId`).
  /// Never assumes payment success from client callbacks or app-switch returns.
  Future<OrderPaymentVerificationResult> verifyOrderPayment({
    required String orderId,
    String? sdkHintCode,
    String? sdkHintMessage,
    bool treatActiveAsCancelled = false,
    String? customBackendUrl,
    http.Client? httpClient,
    Duration retryDelay = const Duration(seconds: 2),
    int maxAttempts = 3,
  }) async {
    final Duration effectiveRetryDelay = testVerifyRetryDelay ?? retryDelay;
    final String activeBackend = customBackendUrl ?? cloudBackendUrl ?? backendBaseUrl;
    final client = httpClient ?? testHttpClient ?? http.Client();
    final bool shouldCloseClient = httpClient == null && testHttpClient == null;
    bool hadTransientError = false;
    String lastRawStatus = 'UNKNOWN';
    String lastMessage = 'Unable to confirm payment status yet.';
    double? lastAmount;
    int? lastPaymentsCount;

    try {
      if (activeBackend.isNotEmpty) {
        final String url =
            '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/cashfree/order-status/${Uri.encodeComponent(orderId)}';

        // If user explicitly cancelled/dropped, check server once immediately so true PAID still wins without slow polling
        final int effectiveAttempts =
            (treatActiveAsCancelled || (sdkHintMessage ?? '').toLowerCase().contains('cancel'))
                ? 1
                : maxAttempts;

        for (int attempt = 1; attempt <= effectiveAttempts; attempt++) {
          try {
            debugPrint('[Cashfree Order] Verifying payment status (attempt $attempt/$effectiveAttempts): $url');
            final headers = await _buildAuthHeaders();
            final response = await client
                .get(Uri.parse(url), headers: headers)
                .timeout(const Duration(seconds: 20));

            Map<String, dynamic> body = {};
            try {
              final decoded = jsonDecode(response.body);
              if (decoded is Map<String, dynamic>) body = decoded;
            } catch (_) {}

            if (response.statusCode == 200) {
              final Map<String, dynamic> gwData =
                  body['data'] is Map<String, dynamic> ? body['data'] as Map<String, dynamic> : {};
              final String rawStatus = (body['orderStatus'] ?? gwData['order_status'] ?? 'ACTIVE').toString().toUpperCase();
              final String? latestPayStatus = body['paymentStatus']?.toString().trim().toUpperCase();
              final String? failureReason = body['failureReason']?.toString().trim();
              final int? payCount = body['paymentsCount'] is num
                  ? (body['paymentsCount'] as num).toInt()
                  : null;
              final bool gwPaid = body['isPaid'] == true ||
                  rawStatus == 'PAID' ||
                  latestPayStatus == 'SUCCESS';
              final double? amt = (gwData['order_amount'] as num?)?.toDouble();

              lastRawStatus = rawStatus;
              lastAmount = amt;
              if (payCount != null) lastPaymentsCount = payCount;

              final classified = classifyGatewayOutcome(
                gatewayOrderStatus: rawStatus,
                gatewayIsPaid: gwPaid,
                latestPaymentStatus: latestPayStatus,
                sdkHintCode: sdkHintCode,
                sdkHintMessage: sdkHintMessage,
                treatActiveAsCancelled: treatActiveAsCancelled,
              );

              if (classified == PaymentVerificationStatus.paid) {
                return OrderPaymentVerificationResult(
                  status: PaymentVerificationStatus.paid,
                  isPaid: true,
                  rawGatewayStatus: rawStatus,
                  verifiedAmount: amt,
                  message: 'Payment verified by gateway.',
                  paymentsCount: payCount,
                );
              }

              if (classified == PaymentVerificationStatus.expired ||
                  classified == PaymentVerificationStatus.cancelled ||
                  classified == PaymentVerificationStatus.failed) {
                final String failMsg = (failureReason != null && failureReason.isNotEmpty)
                    ? failureReason
                    : (sdkHintMessage?.isNotEmpty == true ? sdkHintMessage! : 'Payment failed on gateway.');
                return OrderPaymentVerificationResult(
                  status: classified,
                  isPaid: false,
                  rawGatewayStatus: rawStatus,
                  verifiedAmount: amt,
                  message: classified == PaymentVerificationStatus.expired
                      ? 'Payment session expired before completion.'
                      : classified == PaymentVerificationStatus.cancelled
                          ? 'Payment was cancelled before completion.'
                          : failMsg,
                  paymentsCount: payCount,
                );
              }

              // Pending / ACTIVE: poll briefly if delayed settlement might complete
              if (attempt < effectiveAttempts) {
                if (effectiveRetryDelay > Duration.zero) await Future.delayed(effectiveRetryDelay);
                continue;
              }

              return OrderPaymentVerificationResult(
                status: PaymentVerificationStatus.pending,
                isPaid: false,
                rawGatewayStatus: rawStatus,
                verifiedAmount: amt,
                message: 'Payment confirmation is pending from your bank/UPI app.',
                paymentsCount: payCount,
              );
            }

            if (response.statusCode >= 500 || response.statusCode == 408 || response.statusCode == 429) {
              hadTransientError = true;
              lastMessage = body['error']?.toString() ?? 'Gateway verification temporarily unavailable.';
              if (attempt < effectiveAttempts && effectiveRetryDelay > Duration.zero) {
                await Future.delayed(effectiveRetryDelay * attempt);
                continue;
              }
            } else {
              lastMessage = body['error']?.toString() ?? 'Order status could not be verified.';
              break;
            }
          } catch (e) {
            hadTransientError = true;
            lastMessage = 'Network delay while verifying payment status.';
            debugPrint('[Cashfree Order] Verify attempt $attempt error: $e');
            if (attempt < effectiveAttempts && effectiveRetryDelay > Duration.zero) {
              await Future.delayed(effectiveRetryDelay * attempt);
            }
          }
        }
      }

      // Direct Cashfree order check fallback (only when server secret is explicitly available)
      final bool isLive = useProduction && liveAppId.isNotEmpty;
      final String activeAppId = isLive ? liveAppId : sandboxAppId;
      final String activeSecret = isLive ? liveSecretKey : sandboxSecretKey;
      if (activeAppId.isNotEmpty && activeSecret.isNotEmpty) {
        try {
          final String targetUrl = isLive
              ? 'https://api.cashfree.com/pg/orders/$orderId'
              : 'https://sandbox.cashfree.com/pg/orders/$orderId';
          final response = await client
              .get(
                Uri.parse(targetUrl),
                headers: {
                  'x-client-id': activeAppId,
                  'x-client-secret': activeSecret,
                  'x-api-version': '2023-08-01',
                },
              )
              .timeout(const Duration(seconds: 12));
          final data = jsonDecode(response.body);
          if (response.statusCode == 200 && data is Map<String, dynamic>) {
            final String rawStatus = (data['order_status'] ?? 'ACTIVE').toString().toUpperCase();
            final double? amt = (data['order_amount'] as num?)?.toDouble();
            final classified = classifyGatewayOutcome(
              gatewayOrderStatus: rawStatus,
              gatewayIsPaid: rawStatus == 'PAID',
              sdkHintCode: sdkHintCode,
              sdkHintMessage: sdkHintMessage,
              treatActiveAsCancelled: treatActiveAsCancelled,
            );
            return OrderPaymentVerificationResult(
              status: classified,
              isPaid: classified == PaymentVerificationStatus.paid,
              rawGatewayStatus: rawStatus,
              verifiedAmount: amt,
              message: classified == PaymentVerificationStatus.paid
                  ? 'Payment verified with Cashfree.'
                  : 'Gateway status: $rawStatus',
            );
          }
        } catch (e) {
          hadTransientError = true;
          debugPrint('[Cashfree Order] Direct verify error: $e');
        }
      }

      final fallbackStatus = classifyGatewayOutcome(
        gatewayOrderStatus: lastRawStatus,
        gatewayIsPaid: false,
        sdkHintCode: sdkHintCode,
        sdkHintMessage: sdkHintMessage,
        treatActiveAsCancelled: treatActiveAsCancelled,
      );

      return OrderPaymentVerificationResult(
        status: fallbackStatus,
        isPaid: false,
        rawGatewayStatus: lastRawStatus,
        verifiedAmount: lastAmount,
        message: lastMessage,
        isTransientError: hadTransientError,
        paymentsCount: lastPaymentsCount,
      );
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }

  /// Calls backend 10-minute order cancellation & automatic original-source refund endpoint
  Future<Map<String, dynamic>> cancelOrderWithRefund({
    required String orderId,
    required String userId,
    String reason = 'Cancelled by customer within 10-minute window',
    String? customBackendUrl,
    http.Client? httpClient,
  }) async {
    final String activeBackend = customBackendUrl ?? cloudBackendUrl ?? backendBaseUrl;
    final client = httpClient ?? testHttpClient ?? http.Client();
    final bool shouldCloseClient = httpClient == null && testHttpClient == null;

    try {
      final String url =
          '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/orders/${Uri.encodeComponent(orderId)}/cancel';
      final headers = await _buildAuthHeaders(jsonBody: true);
      final response = await client
          .post(
            Uri.parse(url),
            headers: headers,
            body: jsonEncode({'userId': userId, 'reason': reason}),
          )
          .timeout(const Duration(seconds: 25));

      final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        return data;
      }
      throw Exception(data['error']?.toString() ?? 'Could not cancel order.');
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }

  /// Fetches live synced refund status & gateway reconciliation for a cancelled order
  Future<Map<String, dynamic>> fetchOrderRefundStatus({
    required String orderId,
    String? customBackendUrl,
    http.Client? httpClient,
  }) async {
    final String activeBackend = customBackendUrl ?? cloudBackendUrl ?? backendBaseUrl;
    final client = httpClient ?? testHttpClient ?? http.Client();
    final bool shouldCloseClient = httpClient == null && testHttpClient == null;

    try {
      final String url =
          '${activeBackend.replaceAll(RegExp(r'/+$'), '')}/api/orders/${Uri.encodeComponent(orderId)}/refund-status';
      final headers = await _buildAuthHeaders();
      final response = await client
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 20));
      final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        return data;
      }
      throw Exception(data['error']?.toString() ?? 'Failed to fetch refund status.');
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }




  /// Start Cashfree Checkout (Supports Native UPI Intent, Direct UPI App Launch, or Web Checkout for Cards)
  Future<void> startCheckout({
    required String orderId,
    required String paymentSessionId,
    required CFEnvironment environment,
    String paymentMethod = 'web', // 'upi' or 'card' or 'web'
    String? upiAppPackage, // Specific package like 'com.phonepe.app', 'com.google.android.apps.nbu.paisa.user', 'net.one97.paytm'
    required PaymentSuccessCallback onSuccess,
    required PaymentFailureCallback onFailure,
  }) async {
    init();
    _activeOrderId = orderId;
    _activePaymentSessionId = paymentSessionId;
    _activeEnvironment = environment;
    _hostedFallbackTriggeredForOrder = false;
    _lastErrorCode = null;
    _lastErrorMessage = null;
    _onSuccess = onSuccess;
    _onFailure = onFailure;

    if (testStartCheckoutHandler != null) {
      await testStartCheckoutHandler!(
        orderId: orderId,
        paymentSessionId: paymentSessionId,
        environment: environment,
        paymentMethod: paymentMethod,
        upiAppPackage: upiAppPackage,
        onSuccess: onSuccess,
        onFailure: onFailure,
      );
      return;
    }

    try {
      final session = CFSessionBuilder()
          .setEnvironment(environment)
          .setOrderId(orderId)
          .setPaymentSessionId(paymentSessionId)
          .build();
      _lastSession = session;

      if (paymentMethod == 'upi') {
        try {
          CFUPI upi;
          if (upiAppPackage != null) {
            debugPrint('[Cashfree] Launching specific UPI app intent: $upiAppPackage');
            upi = CFUPIBuilder()
                .setChannel(CFUPIChannel.INTENT)
                .setUPIID(upiAppPackage)
                .build();
          } else {
            debugPrint('[Cashfree] Launching native UPI Intent with UI (all installed apps)');
            upi = CFUPIBuilder()
                .setChannel(CFUPIChannel.INTENT_WITH_UI)
                .build();
          }

          final upiPayment = CFUPIPaymentBuilder()
              .setSession(session)
              .setUPI(upi)
              .build();

          await _cfPaymentGatewayService.doPayment(upiPayment);
          return;
        } catch (upiError) {
          debugPrint('[Cashfree UPI Native Error]: $upiError. Trying native UPI Intent chooser.');
          if (upiAppPackage != null) {
            try {
              final fallbackUpi = CFUPIBuilder()
                  .setChannel(CFUPIChannel.INTENT_WITH_UI)
                  .build();
              final upiFallbackPayment = CFUPIPaymentBuilder()
                  .setSession(session)
                  .setUPI(fallbackUpi)
                  .build();
              await _cfPaymentGatewayService.doPayment(upiFallbackPayment);
              return;
            } catch (fallbackError) {
              debugPrint('[Cashfree UPI Fallback Error]: $fallbackError');
            }
          }
        }
      }

      final theme = CFThemeBuilder()
          .setNavigationBarBackgroundColorColor('#2E7D32') // Sabzee primary green
          .setNavigationBarTextColor('#FFFFFF')
          .setButtonBackgroundColor('#2E7D32')
          .setButtonTextColor('#FFFFFF')
          .setPrimaryFont('Roboto')
          .setSecondaryFont('Roboto')
          .build();

      final payment = CFWebCheckoutPaymentBuilder()
          .setSession(session)
          .setTheme(theme)
          .build();

      await _cfPaymentGatewayService.doPayment(payment);
    } on CFException catch (e) {
      debugPrint('[Cashfree CFException]: ${e.message}');
      onFailure(e.message, orderId);
    } catch (e) {
      debugPrint('[Cashfree Checkout Error]: $e');
      onFailure(e.toString(), orderId);
    }
  }
}
