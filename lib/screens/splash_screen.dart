import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../main.dart';
import '../providers/app_state.dart';
import '../services/notification_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  AppState? _observedAppState;
  VoidCallback? _pendingListener;
  Timer? _failsafeTimer;
  bool _didNavigate = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );

    _controller.forward();

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        final appState = Provider.of<AppState>(context, listen: false);
        if (appState.isAuthLoading || appState.isCatalogLoading) {
          _observedAppState = appState;
          _pendingListener = () {
            if (!appState.isAuthLoading && !appState.isCatalogLoading && mounted) {
              appState.removeListener(_pendingListener!);
              _pendingListener = null;
              _navigate(appState);
            }
          };
          appState.addListener(_pendingListener!);
          // Failsafe so poor/offline cold-start never hangs indefinitely on Splash
          _failsafeTimer?.cancel();
          _failsafeTimer = Timer(const Duration(seconds: 4), () {
            if (mounted && !_didNavigate && !appState.isAuthLoading) {
              if (_pendingListener != null) {
                appState.removeListener(_pendingListener!);
                _pendingListener = null;
              }
              _navigate(appState);
            }
          });
        } else {
          _navigate(appState);
        }
      }
    });
  }

  void _navigate(AppState appState) {
    if (_didNavigate) return;
    _didNavigate = true;
    _failsafeTimer?.cancel();
    _failsafeTimer = null;
    if (appState.userMobile != null && appState.userMobile!.isNotEmpty) {
      appState.setNavIndex(0);
      NotificationService.instance.syncTokenWithSupabase(appState.userMobile!);
      final bool isExplicitlyIncomplete = appState.profileStatus == 'incomplete' &&
          (appState.userName == 'User Name' || appState.userName == 'Customer' || appState.userName.trim().isEmpty);
      if (isExplicitlyIncomplete) {
        Navigator.of(context).pushReplacementNamed('/complete_profile');
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
        final pendingNotif = NotificationService.instance.consumePendingNotificationData();
        if (pendingNotif != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            handleNotificationNavigation(pendingNotif);
          });
        }
      }
    } else {
      NotificationService.instance.consumePendingNotificationData();
      Navigator.of(context).pushReplacementNamed('/login');
    }
  }

  @override
  void dispose() {
    _failsafeTimer?.cancel();
    if (_pendingListener != null && _observedAppState != null) {
      _observedAppState!.removeListener(_pendingListener!);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Image.asset(
        'assets/images/Splash_Screen.png',
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      ),
    );
  }
}
