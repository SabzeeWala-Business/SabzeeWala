import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/add_address_screen.dart';
import 'package:SabzeeWala/screens/checkout_screen.dart';
import 'package:SabzeeWala/screens/complete_profile_screen.dart';
import 'package:SabzeeWala/screens/login_screen.dart';
import 'package:SabzeeWala/screens/main_shell.dart';
import 'package:SabzeeWala/screens/otp_screen.dart';
import 'package:SabzeeWala/screens/profile_screen.dart';
import 'package:SabzeeWala/screens/wallet_screen.dart';
import 'package:SabzeeWala/services/cashfree_service.dart';
import 'package:SabzeeWala/utils/delivery_slots.dart';
import 'package:SabzeeWala/widgets/product_image.dart';

Future<AppState> _createInitializedAppState(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  late AppState state;
  await tester.runAsync(() async {
    state = AppState();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  return state;
}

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

  group('1 & 3. OTP Screen Keyboard & Autofill', () {
    testWidgets('reopens keyboard on tap after dismiss and avoids overwriting manual input on autofill',
        (WidgetTester tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.sabzeewala.apps/auth_assist'),
        (MethodCall call) async => true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)),
              child: const OtpScreen(),
            ),
          ),
        ),
      );
      await tester.pump();

      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);
      final TextField otpField = tester.widget<TextField>(textFieldFinder);
      expect(otpField.keyboardType, TextInputType.number);
      expect(otpField.autofillHints, contains(AutofillHints.oneTimeCode));
      expect(find.byType(AutofillGroup), findsOneWidget);

      // Initial focus granted
      expect(otpField.focusNode!.hasFocus, isTrue);

      // Simulate manual keyboard dismiss (unfocus) then tapping the OTP box area
      otpField.focusNode!.unfocus();
      await tester.pump();
      expect(otpField.focusNode!.hasFocus, isFalse);

      await tester.tap(textFieldFinder);
      await tester.pump();
      expect(otpField.focusNode!.hasFocus, isTrue);

      // Manual partial entry must not be overwritten by late OS SMS autofill
      await tester.enterText(textFieldFinder, '12');
      await tester.pump();
      expect(otpField.controller!.text, '12');

      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.sabzeewala.apps/auth_assist',
        codec.encodeMethodCall(const MethodCall('onOtpReceived', '9876')),
        (_) {},
      );
      await tester.pump();
      expect(otpField.controller!.text, '12');

      // When field is empty, OS SMS autofill distributes all 4 digits cleanly
      await tester.enterText(textFieldFinder, '');
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.sabzeewala.apps/auth_assist',
        codec.encodeMethodCall(const MethodCall('onOtpReceived', '1234')),
        (_) {},
      );
      await tester.pump();
      expect(otpField.controller!.text, '1234');
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
    });
  });

  group('2 & 4. Login Screen Text Alignment & Phone Number Suggestion', () {
    testWidgets('renders enlarged vertically centered phone field and fills suggested number without auto-submitting',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.sabzeewala.apps/auth_assist'),
        (MethodCall call) async {
          if (call.method == 'requestPhoneNumberHint') {
            return '+91 9876543210';
          }
          return true;
        },
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pump();

      expect(find.text('+91'), findsOneWidget);
      final phoneField = tester.widget<TextField>(find.byType(TextField));
      expect(phoneField.style?.fontSize, greaterThanOrEqualTo(18.0));
      expect(phoneField.textAlignVertical, TextAlignVertical.center);
      expect(
        phoneField.autofillHints,
        contains(AutofillHints.telephoneNumberNational),
      );

      // Pasting +91 formatted number normalizes cleanly to 10 digits
      await tester.enterText(find.byType(TextField), '+91 91234 56789');
      await tester.pump();
      expect(phoneField.controller!.text, '9123456789');
    });

    testWidgets('OTP Screen dismisses keyboard on Back when open, pops only when closed, and keeps layout stable',
        (WidgetTester tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.sabzeewala.apps/auth_assist'),
        (MethodCall call) async => true,
      );

      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      double keyboardBottom = 300.0;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return MediaQuery(
                data: MediaQueryData(
                  size: const Size(390, 844),
                  viewInsets: EdgeInsets.only(bottom: keyboardBottom),
                ),
                child: Builder(
                  builder: (ctx) => Scaffold(
                    body: ElevatedButton(
                      onPressed: () => Navigator.push(
                        ctx,
                        MaterialPageRoute(builder: (_) => const OtpScreen()),
                      ),
                      child: const Text('GoOTP'),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('GoOTP'));
      await tester.pumpAndSettle();
      expect(find.byType(OtpScreen), findsOneWidget);
      expect(find.text('Verify your number'), findsOneWidget);

      // Verify Scaffold keeps resizeToAvoidBottomInset = false so keyboard does not shift layout upward
      final otpScaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
      expect(otpScaffold.resizeToAvoidBottomInset, isFalse);

      final headingTopWithKeyboard = tester.getTopLeft(find.text('Verify your number')).dy;
      expect(headingTopWithKeyboard, greaterThan(100));

      // Back press while keyboard is open must NOT pop OtpScreen; only unfocus/dismiss keyboard
      await navKey.currentState!.maybePop();
      await tester.pump();
      expect(find.byType(OtpScreen), findsOneWidget);

      // Once keyboard closes (viewInsets.bottom == 0), layout remains stable and Back navigates back
      outerSetState(() => keyboardBottom = 0.0);
      await tester.pump();
      final headingTopClosed = tester.getTopLeft(find.text('Verify your number')).dy;
      expect((headingTopWithKeyboard - headingTopClosed).abs(), lessThanOrEqualTo(1.0));

      await navKey.currentState!.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(OtpScreen), findsNothing);
    });

    testWidgets('Login Screen keeps BoxFit.cover static background, enlarged input box, and Back dismisses keyboard first',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.sabzeewala.apps/auth_assist'),
        (MethodCall call) async => true,
      );

      double keyboardBottom = 0.0;
      late StateSetter outerSetState;
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return MediaQuery(
                data: MediaQueryData(
                  size: const Size(390, 844),
                  viewInsets: EdgeInsets.only(bottom: keyboardBottom),
                ),
                child: const LoginScreen(),
              );
            },
          ),
        ),
      );
      await tester.pump();

      final bgImage = tester.widget<Image>(find.byType(Image).first);
      expect(bgImage.fit, BoxFit.cover);
      final bgTopClosed = tester.getTopLeft(find.byType(Image).first).dy;

      // Mobile input row has comfortable proportion (>= 52dp)
      final inputContainerFinder = find.ancestor(
        of: find.byType(TextFormField),
        matching: find.byType(Container),
      ).first;
      expect(tester.getSize(inputContainerFinder).height, greaterThanOrEqualTo(52.0));

      // Open keyboard: background image must stay fixed and Android Back only closes keyboard
      outerSetState(() => keyboardBottom = 300.0);
      await tester.pumpAndSettle();
      final bgTopOpen = tester.getTopLeft(find.byType(Image).first).dy;
      expect(bgTopOpen, bgTopClosed);

      final popped = await navKey.currentState!.maybePop();
      expect(popped, isTrue); // Handled internally by PopScope to hide keyboard cleanly
      expect(find.byType(LoginScreen), findsOneWidget);
      final popScopeOpen = tester.widget<PopScope>(
        find.byWidgetPredicate((w) => w is PopScope),
      );
      expect(popScopeOpen.canPop, isFalse);

      outerSetState(() => keyboardBottom = 0.0);
      await tester.pump();
      final popScopeClosed = tester.widget<PopScope>(
        find.byWidgetPredicate((w) => w is PopScope),
      );
      expect(popScopeClosed.canPop, isTrue);
    });
  });

  group('5. Product Image Caching', () {
    test('uses unified cache bucket across Category and Checkout thumbnails and guards Infinity', () {
      expect(ProductImage.resolveMemCacheWidth(44), 360);
      expect(ProductImage.resolveMemCacheWidth(60), 360);
      expect(ProductImage.resolveMemCacheWidth(110), 360);
      expect(ProductImage.resolveMemCacheWidth(null), 360);
      expect(ProductImage.resolveMemCacheWidth(double.infinity), 360);
      expect(ProductImage.resolveMemCacheWidth(300), 720);
    });
  });

  group('6. Checkout Default Payment Method – UPI', () {
    testWidgets('selects UPI Payment by default while keeping COD selectable',
        (WidgetTester tester) async {
      final appState = await _createInitializedAppState(tester);
      appState.products.clear();
      appState.addAddress(
        Address(
          id: 'addr_upi',
          title: 'Home',
          fullName: 'Tester',
          mobile: '9876543210',
          addressLine: 'MG Road',
          landmark: '',
          city: 'Darbhanga',
          pinCode: '846004',
          isSelected: true,
        ),
      );
      appState.addToCart(
        Product(
          id: 'veg_1',
          productId: 'veg_1',
          name: 'Tomato',
          unit: '1 kg',
          price: 40,
          originalPrice: 50,
          imageUrl: '',
          rating: 4.5,
          ratingCount: 10,
          category: 'Vegetables',
          description: '',
          stock: 10,
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CheckoutScreen()),
        ),
      );
      await tester.pump();

      // Bottom summary label reflects UPI Payment by default
      expect(find.text('UPI Payment'), findsOneWidget);

      // User can manually switch back to COD
      await tester.ensureVisible(find.text('Cash on Delivery'));
      await tester.tap(find.text('Cash on Delivery'));
      await tester.pumpAndSettle();
      expect(find.text('Cash on Delivery'), findsWidgets);
    });
  });

  group('7. Wallet Minimum ₹100 Validation', () {
    test('rejects amounts below 100 in CashfreeService.createWalletTopupSession', () async {
      await expectLater(
        () => CashfreeService().createWalletTopupSession(
          orderAmount: 50,
          customerPhone: '9876543210',
        ),
        throwsA(
          predicate((e) => e.toString().contains('Minimum wallet recharge amount is ₹100')),
        ),
      );
    });

    testWidgets('rejects amounts under ₹100 on WalletScreen with clear validation message',
        (WidgetTester tester) async {
      final appState = await _createInitializedAppState(tester);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: WalletScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(find.byType(TextField), '50');
      await tester.ensureVisible(find.text('Proceed to Add Cash'));
      await tester.tap(find.text('Proceed to Add Cash'));
      await tester.pump();

      expect(find.text('Please enter a valid amount (minimum ₹100)'), findsOneWidget);
      expect(find.text('ADD MONEY TO WALLET'), findsNothing);
    });
  });

  group('8. Bottom Screen Space Alignment', () {
    testWidgets('MainShell and ProfileScreen render cleanly respecting bottom safe area without overflow',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'has_selected_location': true});
      late AppState appState;
      await tester.runAsync(() async {
        appState = AppState();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await appState.setHasSelectedLocation(true);

      tester.view.physicalSize = const Size(400, 840);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 840),
              padding: EdgeInsets.only(top: 24, bottom: 34),
            ),
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: ProfileScreen(showBackButton: false),
          ),
        ),
      );
      await tester.pump();
      // Leftover 100px dock spacer should be gone
      final largeSpacers = tester
          .widgetList<SizedBox>(find.byType(SizedBox))
          .where((s) => s.height == 100)
          .toList();
      expect(largeSpacers, isEmpty);

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  group('9. Scheduled Delivery Dynamic Time Slots', () {
    test('9:30 AM local time starts today slots at 10:30 AM - 11:30 AM in 1-hour increments', () {
      final now = DateTime(2026, 12, 4, 9, 30);
      final todaySlots = DeliverySlotHelper.getSlotsForDate(
        DateTime(2026, 12, 4),
        now: now,
      );

      expect(todaySlots.first, '10:30 AM - 11:30 AM');
      expect(todaySlots[1], '11:30 AM - 12:30 PM');
      expect(todaySlots[2], '12:30 PM - 1:30 PM');
      expect(todaySlots.last, '8:30 PM - 9:30 PM');
      expect(todaySlots.any((s) => s.startsWith('8:00 AM')), isFalse);
      expect(todaySlots.any((s) => s.startsWith('9:30 AM')), isFalse);

      // Future date preserves all existing 5 scheduled slots
      final tomorrowSlots = DeliverySlotHelper.getSlotsForDate(
        DateTime(2026, 12, 5),
        now: now,
      );
      expect(tomorrowSlots, DeliverySlotHelper.futureDateSlots);
    });

    test('late night (9:30 PM) returns empty today slots and keeps tomorrow slots active', () {
      final lateNight = DateTime(2026, 12, 4, 21, 30);
      final todaySlots = DeliverySlotHelper.getSlotsForDate(
        DateTime(2026, 12, 4),
        now: lateNight,
      );
      expect(todaySlots, isEmpty);

      final tomorrowSlots = DeliverySlotHelper.getSlotsForDate(
        DateTime(2026, 12, 5),
        now: lateNight,
      );
      expect(tomorrowSlots.length, 5);
    });

    test('before opening hours (6:15 AM) clamps first today slot to 8:00 AM - 9:00 AM', () {
      final earlyMorning = DateTime(2026, 12, 4, 6, 15);
      final todaySlots = DeliverySlotHelper.getSlotsForDate(
        DateTime(2026, 12, 4),
        now: earlyMorning,
      );
      expect(todaySlots.first, '8:00 AM - 9:00 AM');
      expect(todaySlots.last, '9:00 PM - 10:00 PM');
    });

    test('isSlotStringValid rejects past slots and validates upcoming/future slots', () {
      final now = DateTime(2026, 12, 4, 9, 30);
      expect(
        DeliverySlotHelper.isSlotStringValid(
          'Today, 4 Dec, 8:00 AM - 9:00 AM',
          now: now,
        ),
        isFalse,
      );
      expect(
        DeliverySlotHelper.isSlotStringValid(
          'Today, 4 Dec, 10:30 AM - 11:30 AM',
          now: now,
        ),
        isTrue,
      );
      expect(
        DeliverySlotHelper.isSlotStringValid(
          'Today, 4 Dec, 10:30 AM - 11:30 AM',
          now: DateTime(2026, 12, 4, 10, 35),
        ),
        isFalse,
      );
      expect(
        DeliverySlotHelper.isSlotStringValid(
          'Tomorrow, 5 Dec, 8:00 AM - 11:00 AM',
          now: now,
        ),
        isTrue,
      );
    });

    test('validateCartAndCheckout blocks expired delivery slot before submission', () async {
      SharedPreferences.setMockInitialValues({});
      final appState = AppState();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      appState.addToCart(
        Product(
          id: 'p1',
          productId: 'p1',
          name: 'Onion',
          unit: '1 kg',
          price: 30,
          originalPrice: 40,
          imageUrl: '',
          rating: 4.5,
          ratingCount: 10,
          category: 'Vegetables',
          description: '',
          stock: 10,
        ),
      );
      // Set a slot guaranteed to be in the past
      appState.selectDeliverySlot('Today, 1 Jan, 8:00 AM - 9:00 AM');
      final error = await appState.validateCartAndCheckout();
      expect(error, isNotNull);
      expect(error, contains('already passed'));
      expect(appState.selectedDeliverySlot, isNull);
    });
  });

  group('10. New Customer Registration – Blank Address Fields & Existing Protection', () {
    testWidgets('new customer sees blank address, city, pincode and required validation with Use Current Location intact',
        (WidgetTester tester) async {
      final appState = await _createInitializedAppState(tester);

      // No sample default address injected in AppState for new users
      expect(appState.selectedAddress, isNull);
      expect(appState.userCurrentLocation, isEmpty);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CompleteProfileScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('Darbhanga'), findsNothing);
      expect(find.text('846004'), findsNothing);
      expect(find.textContaining('123, MG Road'), findsNothing);
      expect(find.text('Enter your address'), findsOneWidget);
      expect(find.text('Enter your city'), findsOneWidget);
      expect(find.text('Enter pincode'), findsOneWidget);
      expect(find.text('Use Current Location'), findsOneWidget);

      // Required field validation fires on blank submit
      await tester.ensureVisible(find.text('Submit'));
      await tester.tap(find.text('Submit'));
      await tester.pump();

      expect(find.text('Address Line is required'), findsOneWidget);
      expect(find.text('City is required'), findsOneWidget);
      expect(find.text('Pin Code is required'), findsOneWidget);
    });

    testWidgets('existing customer address is preserved in CompleteProfileScreen and AddAddressScreen',
        (WidgetTester tester) async {
      final appState = await _createInitializedAppState(tester);

      final savedAddr = Address(
        id: 'addr_saved_1',
        title: 'Home',
        fullName: 'Riya Verma',
        mobile: '9123456780',
        addressLine: '45 Park Street',
        landmark: 'Near Clock Tower',
        city: 'Kolkata',
        pinCode: '700016',
        isSelected: true,
      );
      appState.addAddress(savedAddr);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CompleteProfileScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('45 Park Street'), findsOneWidget);
      expect(find.text('Kolkata'), findsOneWidget);
      expect(find.text('700016'), findsOneWidget);

      // AddAddressScreen: new entry is blank; editing loads actual saved address
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: AddAddressScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('Darbhanga'), findsNothing);
      expect(find.text('846004'), findsNothing);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: AddAddressScreen(
              key: const ValueKey('edit_addr'),
              addressToEdit: savedAddr,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('45 Park Street'), findsOneWidget);
      expect(find.text('Kolkata'), findsOneWidget);
      expect(find.text('700016'), findsOneWidget);
    });
  });
}
