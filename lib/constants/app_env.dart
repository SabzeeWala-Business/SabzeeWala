class AppEnv {
  // Supabase Configuration (Injected via --dart-define-from-file=.env)
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  // Cashfree Payment Gateway Configuration (Injected via --dart-define-from-file=.env)
  static const String cashfreeLiveAppId = String.fromEnvironment(
    'CASHFREE_LIVE_APP_ID',
    defaultValue: '1454505caa4d61e5d8170d98dfc5054541',
  );

  // Secret key is never stored in the app — backend handles order creation
  static const String cashfreeLiveSecretKey = String.fromEnvironment(
    'CASHFREE_LIVE_SECRET_KEY',
    defaultValue: '',
  );

  static const String cashfreeSandboxAppId = String.fromEnvironment(
    'CASHFREE_SANDBOX_APP_ID',
    defaultValue: 'TEST112769761218910b463ff777e67767967211',
  );

  // Secret key is never stored in the app — backend handles order creation
  static const String cashfreeSandboxSecretKey = String.fromEnvironment(
    'CASHFREE_SANDBOX_SECRET_KEY',
    defaultValue: '',
  );

  static const bool cashfreeUseProduction = bool.fromEnvironment(
    'CASHFREE_USE_PRODUCTION',
    defaultValue: true, // Always PRODUCTION for Play Store builds
  );

  // MSG91 OTP Configuration (Injected via --dart-define-from-file=.env)
  static const String msg91WidgetId = String.fromEnvironment(
    'MSG91_WIDGET_ID',
    defaultValue: '',
  );

  static const String msg91AuthToken = String.fromEnvironment(
    'MSG91_AUTH_KEY',
    defaultValue: '',
  );

  // Backend API URL
  static const String backendApiUrl = String.fromEnvironment(
    'BACKEND_API_URL',
    defaultValue: 'https://sabzeewala.onrender.com',
  );
}
