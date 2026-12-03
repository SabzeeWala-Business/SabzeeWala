import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:SabzeeWala/services/cashfree_service.dart';

void main() {
  group('CashfreeService.verifyWalletPayment', () {
    test('retries transient 503 backend response and credits on recovery', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        expect(request.url.path, '/api/wallet/verify-order');
        if (callCount == 1) {
          return http.Response('{"error":"Service waking up"}', 503);
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'amountAdded': 1.0,
            'newBalance': 101.0,
            'alreadyProcessed': false,
            'message': 'Wallet credited successfully',
          }),
          200,
        );
      });

      final result = await CashfreeService().verifyWalletPayment(
        orderId: 'WLT_TEST_1',
        userId: '9876543210',
        customBackendUrl: 'https://sabzeewala.onrender.com',
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(callCount, 2);
      expect(result['success'], true);
      expect(result['amountAdded'], 1.0);
      expect(result['newBalance'], 101.0);
    });

    test('retries ACTIVE status briefly and succeeds once Cashfree marks PAID', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        if (callCount == 1) {
          return http.Response(
            jsonEncode({'success': false, 'orderStatus': 'ACTIVE', 'message': 'Pending'}),
            400,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'amountAdded': 50.0,
            'newBalance': 50.0,
            'alreadyProcessed': false,
          }),
          200,
        );
      });

      final result = await CashfreeService().verifyWalletPayment(
        orderId: 'WLT_TEST_2',
        userId: '9876543210',
        customBackendUrl: 'https://sabzeewala.onrender.com',
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(callCount, 2);
      expect(result['success'], true);
      expect(result['newBalance'], 50.0);
    });

    test('flags transientError when backend stays unavailable and skips 401 fallback without secret', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        expect(request.url.host, 'sabzeewala.onrender.com');
        return http.Response('Gateway Timeout', 504);
      });

      final result = await CashfreeService().verifyWalletPayment(
        orderId: 'WLT_TEST_3',
        userId: '9876543210',
        customBackendUrl: 'https://sabzeewala.onrender.com',
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(callCount, 3);
      expect(result['success'], false);
      expect(result['transientError'], true);
    });

    test('stops immediately without transientError on terminal EXPIRED status', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response(
          jsonEncode({'success': false, 'orderStatus': 'EXPIRED', 'message': 'Order expired'}),
          400,
        );
      });

      final result = await CashfreeService().verifyWalletPayment(
        orderId: 'WLT_TEST_4',
        userId: '9876543210',
        customBackendUrl: 'https://sabzeewala.onrender.com',
        httpClient: mockClient,
        retryDelay: Duration.zero,
      );

      expect(callCount, 1);
      expect(result['success'], false);
      expect(result['orderStatus'], 'EXPIRED');
      expect(result['transientError'], false);
    });
  });
}
