import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/checkout_screen.dart';
import 'package:SabzeeWala/screens/order_confirmation_screen.dart';
import 'package:SabzeeWala/services/cashfree_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      return Directory.systemTemp.path;
    });
    final originalOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final msg = details.exceptionAsString();
      if (msg.contains('HttpException') ||
          msg.contains('statusCode: 400') ||
          msg.contains('CachedNetworkImage') ||
          msg.contains('Invalid image data')) {
        return;
      }
      originalOnError?.call(details);
    };
  });

  tearDown(() {
    final cf = CashfreeService();
    cf.testHttpClient = null;
    cf.testVerifyRetryDelay = null;
    cf.testStartCheckoutHandler = null;
    cf.testCreateOrderSessionHandler = null;
  });

  group('CashfreeService.verifyOrderPayment gateway classification', () {
    test('marks paid ONLY when gateway orderStatus is PAID', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, '/api/cashfree/order-status/SW1001');
        return http.Response(
          jsonEncode({
            'success': true,
            'orderStatus': 'PAID',
            'isPaid': true,
            'data': {'order_status': 'PAID', 'order_amount': 140},
          }),
          200,
        );
      });

      final res = await CashfreeService().verifyOrderPayment(
        orderId: 'SW1001',
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(res.status, PaymentVerificationStatus.paid);
      expect(res.isPaid, true);
      expect(res.verifiedAmount, 140.0);
    });

    test('treats PAID gateway status as authoritative even if SDK reported cancel', () async {
      final mockClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'orderStatus': 'PAID',
            'isPaid': true,
            'data': {'order_status': 'PAID', 'order_amount': 95},
          }),
          200,
        );
      });

      final res = await CashfreeService().verifyOrderPayment(
        orderId: 'SW1002',
        sdkHintCode: 'action_cancelled',
        sdkHintMessage: 'Transaction cancelled by user',
        treatActiveAsCancelled: true,
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(res.status, PaymentVerificationStatus.paid);
      expect(res.isPaid, true);
    });

    test('never marks ACTIVE/PENDING/FAILED/CANCELLED/EXPIRED as paid', () async {
      final states = <String, PaymentVerificationStatus>{
        'ACTIVE': PaymentVerificationStatus.pending,
        'PENDING': PaymentVerificationStatus.pending,
        'FAILED': PaymentVerificationStatus.failed,
        'CANCELLED': PaymentVerificationStatus.cancelled,
        'USER_DROPPED': PaymentVerificationStatus.cancelled,
        'EXPIRED': PaymentVerificationStatus.expired,
      };

      for (final entry in states.entries) {
        final mockClient = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'orderStatus': entry.key,
              'isPaid': false,
              'data': {'order_status': entry.key, 'order_amount': 100},
            }),
            200,
          );
        });

        final res = await CashfreeService().verifyOrderPayment(
          orderId: 'SW_STATE_${entry.key}',
          httpClient: mockClient,
          retryDelay: Duration.zero,
          maxAttempts: 2,
        );

        expect(res.isPaid, false, reason: '${entry.key} must NEVER be marked paid');
        expect(res.status, entry.value);
      }
    });

    test('handles delayed UPI settlement polling before marking PAID', () async {
      int polls = 0;
      final mockClient = MockClient((_) async {
        polls++;
        if (polls < 3) {
          return http.Response(
            jsonEncode({
              'success': true,
              'orderStatus': 'ACTIVE',
              'isPaid': false,
              'data': {'order_status': 'ACTIVE', 'order_amount': 120},
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'orderStatus': 'PAID',
            'isPaid': true,
            'data': {'order_status': 'PAID', 'order_amount': 120},
          }),
          200,
        );
      });

      final res = await CashfreeService().verifyOrderPayment(
        orderId: 'SW_DELAYED',
        httpClient: mockClient,
        retryDelay: Duration.zero,
        maxAttempts: 3,
      );

      expect(polls, 3);
      expect(res.status, PaymentVerificationStatus.paid);
      expect(res.isPaid, true);
    });
  });

  group('CheckoutScreen UPI flow integration tests', () {
    Future<AppState> createSeededAppState(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      late AppState appState;
      await tester.runAsync(() async {
        appState = AppState();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      appState.products.clear();
      appState.coupons.clear();

      final tomato = Product(
        id: 'veg_tomato_1kg',
        productId: 'veg_tomato',
        name: 'Fresh Tomato',
        unit: '1 kg',
        price: 50,
        originalPrice: 60,
        imageUrl: '',
        rating: 4.8,
        ratingCount: 25,
        category: 'Vegetables',
        description: 'Fresh red tomatoes',
        stock: 20,
      );
      final onion = Product(
        id: 'veg_onion_1kg',
        productId: 'veg_onion',
        name: 'Red Onion',
        unit: '1 kg',
        price: 40,
        originalPrice: 50,
        imageUrl: '',
        rating: 4.5,
        ratingCount: 15,
        category: 'Vegetables',
        description: 'Nashik red onions',
        stock: 20,
      );

      appState.addAddress(
        Address(
          id: 'addr_test_1',
          title: 'Home',
          fullName: 'Rohan Verma',
          mobile: '9876543210',
          addressLine: 'Flat 12, Green Park',
          landmark: 'Near Main Gate',
          city: 'New Delhi',
          pinCode: '110016',
          isSelected: true,
        ),
      );
      appState.addToCart(tomato);
      appState.addToCart(tomato); // Qty = 2
      appState.addToCart(onion); // Qty = 1
      return appState;
    }

    Future<void> openCheckoutAndUpiSheet(WidgetTester tester, AppState appState) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CheckoutScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Place Order'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Google Pay'), findsOneWidget);
    }

    testWidgets('Scenario 1: Verified PAID UPI payment places order, clears cart, and opens confirmation', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_paid_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({'success': true, 'orderStatus': 'PAID', 'isPaid': true, 'data': {'order_status': 'PAID', 'order_amount': 140}}),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onSuccess(orderId);
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
      expect(appState.cartItems, isEmpty);
      expect(appState.orders.length, 1);
      expect(appState.orders.first.paymentMethod, 'UPI');
      expect(appState.orders.first.paymentStatus, 'paid');
    });

    testWidgets('Scenario 2 & 12: Cancelling UPI immediately shows Payment Cancelled and preserves cart quantities', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_cancel_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({'success': true, 'orderStatus': 'ACTIVE', 'isPaid': false, 'data': {'order_status': 'ACTIVE'}}),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onFailure('Transaction cancelled by user', orderId);
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Payment Cancelled'), findsOneWidget);
      expect(find.text('Retry Payment'), findsOneWidget);
      expect(find.byType(OrderConfirmationScreen), findsNothing);
      expect(appState.orders, isEmpty);
      expect(appState.cartCount, 3);
      expect(
        appState.cartItems.firstWhere((i) => i.product.id == 'veg_tomato_1kg').quantity,
        2,
      );
      expect(
        appState.cartItems.firstWhere((i) => i.product.id == 'veg_onion_1kg').quantity,
        1,
      );
    });

    testWidgets('Scenario 3, 4 & 11: Returning to app manually (lifecycle resumed) auto-verifies without fake success', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_abandoned_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({'success': true, 'orderStatus': 'ACTIVE', 'isPaid': false, 'data': {'order_status': 'ACTIVE'}}),
        200,
      ));
      // Simulate UPI app closed/abandoned cleanly without firing SDK callback
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {};

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('PhonePe'));
      await tester.pump();
      await tester.pump();

      // Simulate returning from PhonePe to SabzeeWala
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Payment Pending Verification'), findsOneWidget);
      expect(find.byType(OrderConfirmationScreen), findsNothing);
      expect(appState.orders, isEmpty);
      expect(appState.cartCount, 3);
    });

    testWidgets('Scenario 5 & 9: Failed UPI payment preserves cart and succeeds cleanly on Retry', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      int sessionCalls = 0;
      String? capturedOrderId;
      bool gatewayShouldFail = true;

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async {
        sessionCalls++;
        capturedOrderId = orderId;
        return {'paymentSessionId': 'sess_retry_$sessionCalls', 'orderId': orderId, 'environment': 'SANDBOX'};
      };
      cf.testHttpClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'orderStatus': gatewayShouldFail ? 'FAILED' : 'PAID',
            'isPaid': !gatewayShouldFail,
            'data': {'order_status': gatewayShouldFail ? 'FAILED' : 'PAID', 'order_amount': 140},
          }),
          200,
        );
      });
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        if (gatewayShouldFail) {
          onFailure('Bank server declined transaction', orderId);
        } else {
          onSuccess(orderId);
        }
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Paytm UPI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Payment Failed'), findsOneWidget);
      expect(appState.orders, isEmpty);
      expect(appState.cartCount, 3);

      // Now retry when payment succeeds (reuses active order reference)
      gatewayShouldFail = false;
      await tester.tap(find.text('Retry Payment'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(sessionCalls, 1);
      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
      expect(appState.orders.length, 1);
      expect(appState.orders.first.id, capturedOrderId);
      expect(appState.cartItems, isEmpty);
    });

    testWidgets('Scenario 6 & 7: Delayed pending settlement keeps cart until Refresh confirms PAID', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      bool paidYet = false;

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_pending_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({
          'success': true,
          'orderStatus': paidYet ? 'PAID' : 'ACTIVE',
          'isPaid': paidYet,
          'data': {'order_status': paidYet ? 'PAID' : 'ACTIVE', 'order_amount': 140},
        }),
        200,
      ));
      // Even if SDK calls onSuccess prematurely while server status is ACTIVE, checkout MUST NOT mark confirmed!
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onSuccess(orderId);
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Payment Pending Verification'), findsOneWidget);
      expect(find.byType(OrderConfirmationScreen), findsNothing);
      expect(appState.cartCount, 3);
      expect(appState.orders, isEmpty);

      // Delayed webhook/settlement arrives -> customer taps Refresh
      paidYet = true;
      await tester.tap(find.text('Refresh / Verify Payment Status'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
      expect(appState.orders.length, 1);
      expect(appState.cartItems, isEmpty);
    });

    testWidgets('Scenario 8: Gateway PAID status takes priority even if SDK reported cancellation', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_priority_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({'success': true, 'orderStatus': 'PAID', 'isPaid': true, 'data': {'order_status': 'PAID', 'order_amount': 140}}),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onFailure('User cancelled UPI screen', orderId);
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
      expect(appState.orders.length, 1);
      expect(appState.cartItems, isEmpty);
    });

    testWidgets('Scenario 10 & 13: Rapid multi-clicks create only a single session and zero duplicate orders', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      int sessionCount = 0;

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async {
        sessionCount++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return {'paymentSessionId': 'sess_dup_guard', 'orderId': orderId, 'environment': 'SANDBOX'};
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({'success': true, 'orderStatus': 'PAID', 'isPaid': true, 'data': {'order_status': 'PAID', 'order_amount': 140}}),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onSuccess(orderId);
        onSuccess(orderId); // Duplicate SDK callback should also be ignored safely
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.tap(find.text('Google Pay'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(sessionCount, 1);
      expect(appState.orders.length, 1);
      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
    });

    testWidgets('Scenario 14: ACTIVE Cashfree order with FAILED paymentStatus classifies as FAILED (not stuck pending)', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_fail_pay_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({
          'success': true,
          'orderStatus': 'ACTIVE',
          'isPaid': false,
          'paymentStatus': 'FAILED',
          'failureReason': 'Insufficient funds in UPI account',
          'data': {'order_status': 'ACTIVE', 'order_amount': 140},
        }),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {};

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('PhonePe'));
      await tester.pump();
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Payment Failed'), findsOneWidget);
      expect(find.textContaining('Insufficient funds'), findsOneWidget);
      expect(appState.orders, isEmpty);
      expect(appState.cartCount, 3);
    });

    testWidgets('Scenario 15: Controlled auto-polling recovers delayed pending UPI settlement without manual refresh', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      bool gatewayPaid = false;

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_autopoll_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({
          'success': true,
          'orderStatus': gatewayPaid ? 'PAID' : 'ACTIVE',
          'isPaid': gatewayPaid,
          'paymentStatus': gatewayPaid ? 'SUCCESS' : 'PENDING',
          'data': {'order_status': gatewayPaid ? 'PAID' : 'ACTIVE', 'order_amount': 140},
        }),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {
        onSuccess(orderId);
      };

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Payment Pending Verification'), findsOneWidget);
      expect(appState.orders, isEmpty);

      // Flip gateway/webhook state to PAID and advance 4s auto-poll timer without tapping Refresh
      gatewayPaid = true;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(OrderConfirmationScreen), findsOneWidget);
      expect(appState.orders.length, 1);
      expect(appState.cartItems, isEmpty);
    });

    testWidgets('Scenario 16: Reopening Checkout with unresolved pending payment checks existing order without duplicate session', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      int createSessionCount = 0;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'pending_online_order_recovery',
        jsonEncode({
          'orderId': 'SW9999888877',
          'paymentMethod': 'upi',
          'amount': 142.0,
          'instructions': '',
          'items': [
            {'product_id': 'veg_tomato_1kg', 'variant_id': 'veg_tomato_1kg', 'quantity': 2, 'selected_unit': '1 kg'},
            {'product_id': 'veg_onion_1kg', 'variant_id': 'veg_onion_1kg', 'quantity': 1, 'selected_unit': '1 kg'},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        }),
      );

      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async {
        createSessionCount++;
        return {'paymentSessionId': 'sess_should_not_create', 'orderId': orderId, 'environment': 'SANDBOX'};
      };
      cf.testHttpClient = MockClient((req) async {
        expect(req.url.path, '/api/cashfree/order-status/SW9999888877');
        return http.Response(
          jsonEncode({
            'success': true,
            'orderStatus': 'ACTIVE',
            'isPaid': false,
            'data': {'order_status': 'ACTIVE', 'order_amount': 140},
          }),
          200,
        );
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CheckoutScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Place Order'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(createSessionCount, 0);
      expect(find.text('Payment Pending Verification'), findsOneWidget);
      expect(find.textContaining('SW9999888877'), findsOneWidget);
    });

    test('Scenario 17: classifyGatewayOutcome maps installer_package_not_approved and SDK restriction codes to failed (never pending)', () {
      for (final code in ['installer_package_not_approved', 'not_allowed', 'invalid_request']) {
        final res = CashfreeService.classifyGatewayOutcome(
          gatewayOrderStatus: 'ACTIVE',
          gatewayIsPaid: false,
          sdkHintCode: code,
          sdkHintMessage: 'Installation source blocked',
        );
        expect(res, PaymentVerificationStatus.failed);
      }
    });

    testWidgets('Scenario 18: ACTIVE order with paymentsCount 0 exits endless pending cleanly after 3 auto-polls', (tester) async {
      final appState = await createSeededAppState(tester);
      final cf = CashfreeService();
      cf.testVerifyRetryDelay = Duration.zero;
      cf.testCreateOrderSessionHandler = ({required orderId, required orderAmount, required customerPhone, customerName, customerEmail}) async => {
        'paymentSessionId': 'sess_nopay_1',
        'orderId': orderId,
        'environment': 'SANDBOX',
      };
      cf.testHttpClient = MockClient((_) async => http.Response(
        jsonEncode({
          'success': true,
          'orderStatus': 'ACTIVE',
          'isPaid': false,
          'paymentsCount': 0,
          'data': {'order_status': 'ACTIVE', 'order_amount': 142},
        }),
        200,
      ));
      cf.testStartCheckoutHandler = ({required orderId, required paymentSessionId, required environment, required paymentMethod, upiAppPackage, required onSuccess, required onFailure}) async {};

      await openCheckoutAndUpiSheet(tester, appState);
      await tester.tap(find.text('Google Pay'));
      await tester.pump();
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Payment Pending Verification'), findsOneWidget);

      // Advance 3 x 4s auto-polls with paymentsCount == 0
      for (int i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(find.text('Payment Not Completed'), findsOneWidget);
      expect(find.text('Retry Payment'), findsOneWidget);
      expect(appState.orders, isEmpty);
      expect(appState.cartCount, 3);
    });
  });
}
