import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/category_screen.dart';
import 'package:SabzeeWala/screens/home_screen.dart';
import 'package:SabzeeWala/screens/product_list_screen.dart';
import 'package:SabzeeWala/screens/search_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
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

  Future<AppState> createAppStateWithCategories(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'has_selected_location': true});
    late AppState appState;
    await tester.runAsync(() async {
      appState = AppState();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await appState.setHasSelectedLocation(true);
    });
    appState.addAddress(
      Address(
        id: 'addr_home_test',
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

    final categories = [
      'Vegetables',
      'Fruits',
      'Dairy',
      'Bakery',
      'Snacks',
      'Beverages',
      'Organic Vegetables',
      'New Launch',
    ];
    for (int i = 0; i < categories.length; i++) {
      final cat = categories[i];
      appState.products.add(
        Product(
          id: 'prod_$i',
          productId: 'prod_$i',
          name: 'Fresh $cat Item',
          unit: '500 g',
          price: 45,
          originalPrice: 55,
          imageUrl: '',
          rating: 4.5,
          ratingCount: 10,
          category: cat,
          description: 'Test product for $cat',
          stock: 15,
        ),
      );
    }
    return appState;
  }

  void assertSearchInputAutoFocused(WidgetTester tester) {
    final textFieldFinder = find.byType(TextField);
    expect(textFieldFinder, findsOneWidget);
    final textField = tester.widget<TextField>(textFieldFinder);
    expect(textField.autofocus, isTrue);
    expect(textField.focusNode?.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  }

  testWidgets('Home Screen search bar opens SearchScreen with active keyboard focus in one tap', (tester) async {
    final appState = await createAppStateWithCategories(tester);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Search vegetables, fruits, dairy...'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SearchScreen), findsOneWidget);
    assertSearchInputAutoFocused(tester);

    // User can type immediately without a second tap
    await tester.enterText(find.byType(TextField), 'Tomato');
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, 'Tomato');
    expect(find.text('Tomato'), findsWidgets);
  });

  testWidgets('CategoryScreen search button opens SearchScreen with auto-focused input', (tester) async {
    final appState = await createAppStateWithCategories(tester);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(home: CategoryScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.search).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SearchScreen), findsOneWidget);
    assertSearchInputAutoFocused(tester);
  });

  testWidgets('Every product category ProductListScreen opens SearchScreen with immediate focus & re-opens after dismiss', (tester) async {
    final appState = await createAppStateWithCategories(tester);
    final categories = [
      'Vegetables',
      'Fruits',
      'Dairy',
      'Bakery',
      'Snacks',
      'Beverages',
      'Organic Vegetables',
      'New Launch',
    ];

    for (final cat in categories) {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: ProductListScreen(categoryName: cat),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byIcon(Icons.search).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(SearchScreen), findsOneWidget, reason: 'Failed opening Search from $cat');
      assertSearchInputAutoFocused(tester);

      // Dismiss keyboard / unfocus, then tap search input again -> reopens cleanly
      final textField = tester.widget<TextField>(find.byType(TextField));
      textField.focusNode!.unfocus();
      await tester.pump();
      expect(textField.focusNode!.hasFocus, isFalse);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(textField.focusNode!.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    }
  });
}
