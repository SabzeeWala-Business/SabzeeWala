import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'supabase_service.dart';

/// Top-level background message handler for FCM
/// Must be outside of any class to run in its own isolate
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  if (kDebugMode) {
    print('FCM Background message received: ${message.messageId}');
  }
}

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  FirebaseMessaging? get _fcm =>
      Firebase.apps.isEmpty ? null : FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<String>? _tokenRefreshSub;
  Map<String, dynamic>? _pendingInitialNotificationData;

  Map<String, dynamic>? consumePendingNotificationData() {
    final pending = _pendingInitialNotificationData;
    _pendingInitialNotificationData = null;
    return pending;
  }

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'sabzee_orders_channel',
    'Sabzee Order Updates & Deals',
    description: 'Notifications for grocery orders, delivery status, and offers',
    importance: Importance.high,
    playSound: true,
  );

  /// Initializes permissions, local notification plugin, and FCM listeners
  Future<void> initialize({Function(Map<String, dynamic> data)? onNotificationTap}) async {
    final fcm = _fcm;
    if (fcm == null) return;

    // 1. Request notification permissions (required on iOS and Android 13+)
    NotificationSettings settings = await fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    if (kDebugMode) {
      print('FCM notification permission status: ${settings.authorizationStatus}');
    }

    // 2. Initialize local notifications for heads-up foreground banners
    const androidSettings = AndroidInitializationSettings('@mipmap/launcher_icon');
    const darwinSettings = DarwinInitializationSettings();
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (response) {
        if (response.payload != null && onNotificationTap != null) {
          try {
            final data = jsonDecode(response.payload!) as Map<String, dynamic>;
            onNotificationTap(data);
          } catch (e) {
            if (kDebugMode) print('Error parsing notification payload: $e');
          }
        }
      },
    );

    // 3. Create the Android notification channel
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);

    // 4. Configure foreground presentation options
    await fcm.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    // 5. Handle foreground notifications
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      _showLocalNotification(message);
    });

    // 6. Handle notification click when app is opened from background
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      if (onNotificationTap != null) {
        onNotificationTap(message.data);
      }
    });

    // 7. Store terminated-state notification tap until Splash finishes auth/navigation
    final RemoteMessage? initialMessage = await fcm.getInitialMessage();
    if (initialMessage != null && initialMessage.data.isNotEmpty) {
      _pendingInitialNotificationData = Map<String, dynamic>.from(initialMessage.data);
    }

    // 8. Log FCM Device Token for easy testing in Firebase Console
    await logFcmToken();
  }

  /// Displays a heads-up notification banner when message arrives while app is open
  Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    final android = message.notification?.android;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString() ?? '';

    if ((title != null || body.isNotEmpty) && !kIsWeb) {
      final int safeNotificationId =
          (notification?.hashCode ?? message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch) &
              0x7FFFFFFF;
      await _localNotifications.show(
        safeNotificationId,
        title ?? 'SabzeeWala',
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            icon: android?.smallIcon ?? '@mipmap/launcher_icon',
            styleInformation: BigTextStyleInformation(body),
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        payload: jsonEncode(message.data),
      );
    }
  }

  /// Retrieves and logs the FCM Device Token
  Future<String?> logFcmToken() async {
    try {
      final fcm = _fcm;
      if (fcm == null) return null;
      final String? token = await fcm.getToken();
      if (kDebugMode) {
        print('\n======================================================');
        print('🔔 SabzeeWala FCM Device Token:');
        print(token);
        print('======================================================\n');
      }
      return token;
    } catch (e) {
      if (kDebugMode) print('Failed to get FCM token: $e');
      return null;
    }
  }

  /// Updates users.fcm_token matching either id or 10-digit mobile
  Future<void> _persistTokenToSupabase(String userIdentifier, String token) async {
    final client = SupabaseService().client;
    if (client == null || token.isEmpty || userIdentifier.trim().isEmpty) return;

    final payload = {
      'fcm_token': token,
      'last_active_time': DateTime.now().toIso8601String(),
    };

    final updatedById = await client
        .from('users')
        .update(payload)
        .eq('id', userIdentifier)
        .select('id');

    if ((updatedById as List).isEmpty) {
      final digits = userIdentifier.replaceAll(RegExp(r'\D'), '');
      final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
      if (last10.isNotEmpty) {
        await client.from('users').update(payload).eq('mobile', last10);
      }
    }
  }

  /// Syncs FCM Token with the Supabase users table for targeted push alerts
  Future<void> syncTokenWithSupabase(String userMobile) async {
    try {
      final fcm = _fcm;
      if (fcm == null) return;
      final String? token = await fcm.getToken();
      if (token != null && token.isNotEmpty) {
        await _persistTokenToSupabase(userMobile, token);
        if (kDebugMode) {
          print('FCM Token successfully synced to Supabase for $userMobile');
        }
      }

      // Replace any previous listener so multiple calls do not leak subscriptions
      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = fcm.onTokenRefresh.listen((newToken) async {
        await _persistTokenToSupabase(userMobile, newToken);
      });
    } catch (e) {
      if (kDebugMode) print('Failed to sync FCM token with Supabase: $e');
    }
  }

  /// Clears stored FCM token on logout so the next account on this device does not receive old alerts
  Future<void> clearTokenOnLogout(String? userIdentifier) async {
    try {
      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = null;
      _pendingInitialNotificationData = null;
      final client = SupabaseService().client;
      if (client == null || userIdentifier == null || userIdentifier.trim().isEmpty) return;
      final digits = userIdentifier.replaceAll(RegExp(r'\D'), '');
      final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
      await client.from('users').update({'fcm_token': null}).eq('id', userIdentifier);
      if (last10.isNotEmpty) {
        await client.from('users').update({'fcm_token': null}).eq('mobile', last10);
      }
    } catch (e) {
      if (kDebugMode) print('Failed to clear FCM token on logout: $e');
    }
  }
}
