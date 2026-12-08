import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:sendotp_flutter_sdk/sendotp_flutter_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/app_env.dart';
import '../constants/colors.dart';
import '../providers/app_state.dart';
import '../services/supabase_service.dart';
import '../utils/smooth_route.dart';
import 'address_screen.dart';
import 'favorites_screen.dart';
import 'orders_screen.dart';
import 'wallet_screen.dart';

class ProfileScreen extends StatefulWidget {
  final bool showBackButton;
  const ProfileScreen({super.key, this.showBackButton = true});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const String _avatarUrlPrefKey = 'user_profile_image_url';
  static const String _avatarPresetPrefKey = 'user_profile_avatar_preset';
  static const String _pushEnabledPrefKey = 'settings_push_enabled';
  static const String _whatsappEnabledPrefKey = 'settings_whatsapp_enabled';

  String _avatarUrl = '';
  String _avatarPreset = 'initial'; // initial | user_avatar | brand
  String _appVersionLabel = 'v1.0.8 (Build 9)';
  bool _pushNotificationsEnabled = true;
  bool _whatsappUpdatesEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadAvatarPreferences();
    _loadAppMetaAndSettings();
  }

  Future<void> _loadAppMetaAndSettings() async {
    try {
      final results = await Future.wait([
        PackageInfo.fromPlatform(),
        SharedPreferences.getInstance(),
      ]);
      final info = results[0] as PackageInfo;
      final prefs = results[1] as SharedPreferences;
      if (!mounted) return;
      setState(() {
        _appVersionLabel = 'v${info.version} (Build ${info.buildNumber})';
        _pushNotificationsEnabled = prefs.getBool(_pushEnabledPrefKey) ?? true;
        _whatsappUpdatesEnabled = prefs.getBool(_whatsappEnabledPrefKey) ?? true;
      });
    } catch (_) {}
  }

  Future<void> _loadAvatarPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _avatarUrl = prefs.getString(_avatarUrlPrefKey) ?? '';
        _avatarPreset = prefs.getString(_avatarPresetPrefKey) ?? 'initial';
      });
    } catch (_) {}
  }

  Future<void> _saveAvatarPreferences(String imageUrl, String preset) async {
    if (mounted) {
      setState(() {
        _avatarUrl = imageUrl.trim();
        _avatarPreset = preset;
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_avatarUrlPrefKey, imageUrl.trim());
      await prefs.setString(_avatarPresetPrefKey, preset);
    } catch (_) {}
  }

  String _format10DigitMobile(String? raw) {
    final digits = (raw ?? '9876543210').replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) return digits.substring(digits.length - 10);
    if (digits.isEmpty) return '9876543210';
    return digits;
  }

  String _displayInitial(String userName) {
    final clean = userName.trim();
    if (clean.isEmpty || clean == 'User Name') return 'S';
    return clean[0].toUpperCase();
  }

  Widget _buildAvatarVisual({
    required String userName,
    required String imageUrl,
    required String preset,
    double size = 76,
    Color monogramColor = const Color(0xFF1B5E20),
    Color monogramBg = Colors.white,
  }) {
    Widget fallbackMonogram() {
      return Container(
        width: size,
        height: size,
        color: monogramBg,
        alignment: Alignment.center,
        child: Text(
          _displayInitial(userName),
          style: TextStyle(
            fontSize: size * 0.42,
            fontWeight: FontWeight.w900,
            color: monogramColor,
          ),
        ),
      );
    }

    Widget content;
    if (imageUrl.trim().isNotEmpty) {
      content = Image.network(
        imageUrl.trim(),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else if (preset == 'user_avatar') {
      content = Image.asset(
        'assets/images/user_avatar.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else if (preset == 'brand') {
      content = Image.asset(
        'assets/images/SabzeeWala icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else {
      content = fallbackMonogram();
    }

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final userName = appState.userName;
    final displayName = userName == 'User Name' ? 'Sabzee Customer' : userName;
    final userPhone = _format10DigitMobile(appState.userMobile);
    final bool hasRealEmail =
        appState.userEmail.isNotEmpty && appState.userEmail != 'user@example.com';

    return Scaffold(
      backgroundColor: const Color(0xFFF5F8F5),
      appBar: AppBar(
        title: const Text(
          'My Profile',
          style: TextStyle(
            color: AppColors.textDark,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        centerTitle: false,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0.4,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: AppColors.textDark,
            size: 18,
          ),
          onPressed: () {
            if (widget.showBackButton) {
              Navigator.pop(context);
            } else {
              Provider.of<AppState>(context, listen: false).setNavIndex(0);
            }
          },
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: () => _showEditProfileDialog(context, appState),
              icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.primary),
              label: const Text(
                'Edit',
                style: TextStyle(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: AppColors.primaryLight,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
        ],
        automaticallyImplyLeading: true,
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Upgraded Hero Profile Card
            Container(
              margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF14532D),
                    Color(0xFF1B5E20),
                    Color(0xFF2E7D32),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF1B5E20).withValues(alpha: 0.24),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -28,
                    top: -28,
                    child: Container(
                      width: 132,
                      height: 132,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  Positioned(
                    left: -20,
                    bottom: -36,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Profile Avatar with Camera Badge
                            GestureDetector(
                              onTap: () => _showEditProfileDialog(context, appState),
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.85),
                                        width: 2.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.16),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: _buildAvatarVisual(
                                      userName: userName,
                                      imageUrl: _avatarUrl,
                                      preset: _avatarPreset,
                                      size: 74,
                                    ),
                                  ),
                                  Positioned(
                                    right: -2,
                                    bottom: -2,
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: const Color(0xFF1B5E20),
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.15),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.camera_alt_rounded,
                                        size: 13,
                                        color: Color(0xFF1B5E20),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            // User Identity Summary
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.phone_iphone_rounded,
                                        size: 13,
                                        color: Colors.white.withValues(alpha: 0.85),
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          '+91 $userPhone',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: Colors.white.withValues(alpha: 0.92),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (hasRealEmail) ...[
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.mail_outline_rounded,
                                          size: 13,
                                          color: Colors.white.withValues(alpha: 0.82),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            appState.userEmail,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.white.withValues(alpha: 0.86),
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  GestureDetector(
                                    onTap: () => _showEditProfileDialog(context, appState),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.35),
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.edit_rounded,
                                            size: 12,
                                            color: Colors.white,
                                          ),
                                          SizedBox(width: 5),
                                          Text(
                                            'Edit Profile',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Quick Snapshot Metrics Row
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: _buildStatCard(
                      icon: Icons.shopping_bag_outlined,
                      label: 'Orders',
                      value: '${appState.orders.length}',
                      color: const Color(0xFF2E7D32),
                      bgColor: const Color(0xFFE8F5E9),
                      onTap: () => Navigator.push(
                        context,
                        smoothRoute(const OrdersScreen()),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildStatCard(
                      icon: Icons.account_balance_wallet_outlined,
                      label: 'Wallet',
                      value: '₹${appState.walletBalance.toStringAsFixed(0)}',
                      color: const Color(0xFF1565C0),
                      bgColor: const Color(0xFFE3F2FD),
                      onTap: () => Navigator.push(
                        context,
                        smoothRoute(const WalletScreen()),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildStatCard(
                      icon: Icons.favorite_border_rounded,
                      label: 'Favorites',
                      value: '${appState.favoriteProducts.length}',
                      color: const Color(0xFFD81B60),
                      bgColor: const Color(0xFFFCE4EC),
                      onTap: () => Navigator.push(
                        context,
                        smoothRoute(const FavoritesScreen()),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            if (appState.profileStatus == 'incomplete')
              _buildIncompleteBanner(context, appState),

            // 3. Personal Details & Address Card
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE3EBE3), width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Row(
                          children: [
                            Icon(
                              Icons.badge_outlined,
                              size: 18,
                              color: AppColors.primary,
                            ),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Account Details',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () => _showEditProfileDialog(context, appState),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryLight,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Text(
                            'Update Info',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 22, color: Color(0xFFF0F4F0)),

                  _buildAccountDetailRow(
                    icon: Icons.person_outline_rounded,
                    label: 'Full Name',
                    value: displayName,
                    onTap: () => _showEditProfileDialog(context, appState),
                  ),
                  const SizedBox(height: 12),
                  _buildAccountDetailRow(
                    icon: Icons.email_outlined,
                    label: 'Email Address',
                    value: hasRealEmail ? appState.userEmail : 'Tap to add your email',
                    isPlaceholder: !hasRealEmail,
                    onTap: () => _showEditProfileDialog(context, appState),
                  ),
                  const SizedBox(height: 12),
                  _buildAccountDetailRow(
                    icon: Icons.phone_outlined,
                    label: 'Mobile Number',
                    value: '+91 $userPhone',
                    onTap: () => _showEditProfileDialog(context, appState),
                  ),
                  const Divider(height: 22, color: Color(0xFFF0F4F0)),

                  // Address Details
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F5E9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.location_on_outlined,
                          size: 18,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            if (appState.addresses.isEmpty) {
                              return Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      'No address added yet',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Colors.grey.shade500,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        smoothRoute(const AddressScreen()),
                                      );
                                    },
                                    child: const Text(
                                      '+ Add',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            }

                            final addr = appState.addresses.firstWhere(
                              (a) => a.isSelected,
                              orElse: () => appState.addresses.first,
                            );

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryLight,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          addr.title.toUpperCase(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          smoothRoute(const AddressScreen()),
                                        );
                                      },
                                      child: const Text(
                                        'Change / Edit',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  addr.addressLine,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.grey.shade800,
                                  ),
                                ),
                                if (addr.landmark.isNotEmpty)
                                  Text(
                                    'Landmark: ${addr.landmark}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                                Text(
                                  '${addr.city} - ${addr.pinCode}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // 4. Activity & Shopping Group
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                'SHOPPING & REWARDS',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textLight,
                  letterSpacing: 0.7,
                ),
              ),
            ),
            _buildOptionTile(
              icon: Icons.receipt_long_outlined,
              title: 'My Orders',
              subtitle: 'Track live & past deliveries',
              iconColor: const Color(0xFF2E7D32),
              iconBgColor: const Color(0xFFE8F5E9),
              onTap: () {
                Navigator.push(
                  context,
                  smoothRoute(const OrdersScreen()),
                );
              },
            ),
            _buildOptionTile(
              icon: Icons.account_balance_wallet_outlined,
              title: 'Sabzee Wallet',
              subtitle: 'Add cash, refunds & balance',
              iconColor: const Color(0xFF1E88E5),
              iconBgColor: const Color(0xFFE3F2FD),
              onTap: () {
                Navigator.push(
                  context,
                  smoothRoute(const WalletScreen()),
                );
              },
            ),
            _buildOptionTile(
              icon: Icons.favorite_border,
              title: 'My Favorites',
              subtitle: 'Your saved veggies & fruits',
              iconColor: const Color(0xFFE91E63),
              iconBgColor: const Color(0xFFFCE4EC),
              onTap: () {
                Navigator.push(
                  context,
                  smoothRoute(const FavoritesScreen()),
                );
              },
            ),
            _buildOptionTile(
              icon: Icons.confirmation_number_outlined,
              title: 'My Coupons',
              subtitle: 'Available promo codes & deals',
              iconColor: const Color(0xFFFF9800),
              iconBgColor: const Color(0xFFFFF3E0),
              onTap: () => _showCouponsSheet(context),
            ),

            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Text(
                'SUPPORT & ACCOUNT',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textLight,
                  letterSpacing: 0.7,
                ),
              ),
            ),
            _buildOptionTile(
              icon: Icons.help_outline_outlined,
              title: 'Help & Support',
              subtitle: 'Call, WhatsApp & email help',
              iconColor: const Color(0xFF00ACC1),
              iconBgColor: const Color(0xFFE0F7FA),
              onTap: () => _showHelpSupportDialog(context),
            ),
            _buildOptionTile(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy Policy',
              subtitle: 'Data & security policies',
              iconColor: const Color(0xFF2E7D32),
              iconBgColor: const Color(0xFFE8F5E9),
              onTap: () async {
                final uri = Uri.parse("https://sabzeeewala.netlify.app/privacy-policy");
                try {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("Opening Privacy Policy...")),
                    );
                  }
                }
              },
            ),
            _buildOptionTile(
              icon: Icons.settings_outlined,
              title: 'Settings',
              subtitle: 'Notifications & account options',
              iconColor: const Color(0xFF607D8B),
              iconBgColor: const Color(0xFFECEFF1),
              onTap: () => _showSettingsDialog(context),
            ),
            _buildOptionTile(
              icon: Icons.logout,
              title: 'Logout',
              subtitle: 'Sign out safely',
              iconColor: const Color(0xFFD32F2F),
              iconBgColor: const Color(0xFFFFEBEE),
              titleColor: Colors.red.shade800,
              onTap: () async {
                await appState.logout();
                if (context.mounted) {
                  Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE3EBE3)),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: bgColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 17, color: color),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: AppColors.textDark,
                ),
              ),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textLight,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAccountDetailRow({
    required IconData icon,
    required String label,
    required String value,
    bool isPlaceholder = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F8F3),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textLight,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isPlaceholder ? AppColors.primary : AppColors.textDark,
                      fontWeight: FontWeight.w700,
                      fontStyle: isPlaceholder ? FontStyle.italic : FontStyle.normal,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.edit_outlined, size: 15, color: Colors.grey.shade400),
          ],
        ),
      ),
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    Color? iconColor,
    Color? iconBgColor,
    Color? titleColor,
  }) {
    return Container(
      margin: const EdgeInsets.only(left: 16, right: 16, bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFFE7EFE7), width: 1.1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.015),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(15),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: iconBgColor ?? const Color(0xFFF1F8E9),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: iconColor ?? AppColors.primary, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: titleColor ?? AppColors.textDark,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textLight,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: Colors.grey.shade400, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context, AppState appState) {
    final currentPhone = _format10DigitMobile(appState.userMobile);
    final nameController = TextEditingController(
      text: appState.userName == 'User Name' ? '' : appState.userName,
    );
    final emailController = TextEditingController(
      text: appState.userEmail == 'user@example.com' ? '' : appState.userEmail,
    );
    final phoneController = TextEditingController(text: currentPhone);
    final imageUrlController = TextEditingController(text: _avatarUrl);
    String selectedPreset = _avatarPreset;
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              title: const Row(
                children: [
                  Icon(Icons.manage_accounts_outlined, color: AppColors.primary),
                  SizedBox(width: 8),
                  Text(
                    'Edit Profile',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                ],
              ),
              content: SizedBox(
                width: 360,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Live Profile Photo Preview + Avatar Presets
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.primary, width: 2),
                            ),
                            child: _buildAvatarVisual(
                              userName: nameController.text.trim().isNotEmpty
                                  ? nameController.text.trim()
                                  : appState.userName,
                              imageUrl: imageUrlController.text.trim(),
                              preset: selectedPreset,
                              size: 68,
                              monogramBg: AppColors.primaryLight,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Choose Avatar or Add Image URL',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textLight,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _buildPresetChip(
                              label: 'Initial',
                              selected: imageUrlController.text.trim().isEmpty &&
                                  selectedPreset == 'initial',
                              onTap: () {
                                setDialogState(() {
                                  imageUrlController.clear();
                                  selectedPreset = 'initial';
                                });
                              },
                            ),
                            const SizedBox(width: 6),
                            _buildPresetChip(
                              label: 'Photo',
                              selected: imageUrlController.text.trim().isEmpty &&
                                  selectedPreset == 'user_avatar',
                              onTap: () {
                                setDialogState(() {
                                  imageUrlController.clear();
                                  selectedPreset = 'user_avatar';
                                });
                              },
                            ),
                            const SizedBox(width: 6),
                            _buildPresetChip(
                              label: 'Brand',
                              selected: imageUrlController.text.trim().isEmpty &&
                                  selectedPreset == 'brand',
                              onTap: () {
                                setDialogState(() {
                                  imageUrlController.clear();
                                  selectedPreset = 'brand';
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: imageUrlController,
                          onChanged: (_) => setDialogState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Profile Image URL (Optional)',
                            hintText: 'https://example.com/photo.jpg',
                            prefixIcon: const Icon(Icons.image_outlined, size: 19),
                            suffixIcon: imageUrlController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 17),
                                    onPressed: () {
                                      setDialogState(() {
                                        imageUrlController.clear();
                                      });
                                    },
                                  )
                                : null,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                            ),
                            isDense: true,
                          ),
                          validator: (val) {
                            final rawUrl = (val ?? '').trim();
                            if (rawUrl.isEmpty) return null;
                            final parsed = Uri.tryParse(rawUrl);
                            if (parsed == null ||
                                !parsed.hasScheme ||
                                (parsed.scheme != 'http' && parsed.scheme != 'https') ||
                                parsed.host.isEmpty) {
                              return 'Enter a valid image URL (http/https)';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: nameController,
                          onChanged: (_) => setDialogState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Full Name',
                            prefixIcon: const Icon(Icons.person_outline, size: 19),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                            ),
                            isDense: true,
                          ),
                          validator: (val) =>
                              val == null || val.trim().isEmpty ? 'Name cannot be empty' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            labelText: 'Email Address',
                            prefixIcon: const Icon(Icons.email_outlined, size: 19),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                            ),
                            isDense: true,
                          ),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) {
                              return 'Email cannot be empty';
                            }
                            if (!RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$')
                                .hasMatch(val.trim())) {
                              return 'Enter a valid email address';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: phoneController,
                          keyboardType: TextInputType.phone,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(10),
                          ],
                          decoration: InputDecoration(
                            labelText: 'Mobile Number',
                            prefixText: '+91 ',
                            prefixIcon: const Icon(Icons.phone_outlined, size: 19),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                            ),
                            isDense: true,
                          ),
                          validator: (val) {
                            final cleaned = (val ?? '').replaceAll(RegExp(r'\D'), '');
                            if (cleaned.length != 10) {
                              return 'Enter a valid 10-digit mobile number';
                            }
                            return null;
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final updatedPhone =
                          phoneController.text.replaceAll(RegExp(r'\D'), '');
                      final nameVal = nameController.text.trim();
                      final emailVal = emailController.text.trim();
                      final imgVal = imageUrlController.text.trim();

                      bool phoneChanged = updatedPhone != currentPhone && updatedPhone.length == 10;
                      if (phoneChanged) {
                        final verified = await _verifyPhoneChangeOtp(updatedPhone);
                        if (!verified) return;
                      }

                      if (!mounted) return;
                      if (phoneChanged) {
                        final normalizedPhone = '91$updatedPhone';
                        appState.setUserMobile(normalizedPhone);
                      }
                      appState.updateProfile(nameVal, emailVal);
                      _saveAvatarPreferences(imgVal, selectedPreset);
                      if (dialogContext.mounted) {
                        Navigator.pop(dialogContext);
                      }
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Profile updated successfully'),
                            backgroundColor: AppColors.primary,
                          ),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<bool> _verifyPhoneChangeOtp(String phone10) async {
    try {
      final exists12 = await SupabaseService().checkUserExists('91$phone10');
      final exists10 = await SupabaseService().checkUserExists(phone10);
      if (exists12 != null || exists10 != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This mobile number is already registered to another account.'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return false;
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not verify number availability. Please check your connection.'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }

    String reqId = '';
    final bool isDemo = phone10 == '9876543210' || phone10 == '9876543211';

    try {
      OTPWidget.initializeWidget(AppEnv.msg91WidgetId, AppEnv.msg91AuthToken);
      if (!isDemo) {
        final res = await OTPWidget.sendOTP({'identifier': '91$phone10'});
        final type = res?['type']?.toString().toLowerCase() ?? '';
        final status = res?['status']?.toString().toLowerCase() ?? '';
        if (type == 'success' || status == 'success') {
          reqId = res?['message']?.toString() ?? res?['reqId']?.toString() ?? '';
        } else {
          reqId = res?['reqId']?.toString() ?? res?['requestID']?.toString() ?? '';
        }
        if (reqId.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(res?['message']?.toString() ?? 'Could not send OTP to +91 $phone10'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return false;
        }
      } else {
        reqId = 'mock_verification_id';
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('OTP request failed: $e'), backgroundColor: Colors.redAccent),
        );
      }
      return false;
    }

    if (!mounted) return false;
    final otpCtrl = TextEditingController();
    bool isSubmitting = false;
    String? otpError;

    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Verify New Mobile', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter the 4-digit OTP sent to +91 $phone10 to confirm this number change.',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: otpCtrl,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                onChanged: (_) {
                  if (otpError != null) {
                    setS(() => otpError = null);
                  }
                },
                decoration: InputDecoration(
                  hintText: '4-digit OTP',
                  counterText: '',
                  errorText: otpError,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final code = otpCtrl.text.trim();
                      if (code.length != 4) {
                        setS(() => otpError = 'Enter a 4-digit OTP');
                        return;
                      }
                      setS(() {
                        isSubmitting = true;
                        otpError = null;
                      });
                      bool ok = false;
                      if (isDemo && (code == '1234' || code == '0000')) {
                        ok = true;
                      } else if (!isDemo) {
                        try {
                          final vRes = await OTPWidget.verifyOTP({'reqId': reqId, 'otp': code});
                          final t = vRes?['type']?.toString().toLowerCase() ?? '';
                          final m = vRes?['message']?.toString().toLowerCase() ?? '';
                          if (t == 'success' || m.contains('verified')) ok = true;
                        } catch (_) {}
                      }
                      if (!ctx.mounted) return;
                      if (ok) {
                        Navigator.pop(ctx, true);
                      } else {
                        setS(() {
                          isSubmitting = false;
                          otpError = 'Invalid OTP code. Please try again.';
                        });
                      }
                    },
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Verify'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 300), otpCtrl.dispose);
    });

    return verified == true;
  }

  Widget _buildPresetChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : const Color(0xFFF3F6F3),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.primary : const Color(0xFFDCE4DC),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppColors.textDark,
          ),
        ),
      ),
    );
  }

  Widget _buildIncompleteBanner(BuildContext context, AppState appState) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFFE082), width: 1.3),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: const BoxDecoration(
              color: Color(0xFFFFA000),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Profile Incomplete",
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFE65100),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  "Add your photo, name, email & number.",
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFBF360C),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton(
            onPressed: () => _showEditProfileDialog(context, appState),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE65100),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              elevation: 0,
            ),
            child: const Text(
              "Complete",
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }


  void _showCouponsSheet(BuildContext context) {
    final coupons = [
      {"code": "WELCOME50", "desc": "Get flat 50% off on your first order!"},
      {"code": "FRESH10", "desc": "Get flat 10% off on fresh vegetables and fruits."},
      {"code": "FREE299", "desc": "Get free delivery on orders above ₹299."}
    ];

    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SingleChildScrollView(
          child: Container(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Available Coupons",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textDark),
                ),
                const SizedBox(height: 16),
                ...coupons.map((coupon) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    color: const Color(0xFFF9FBF9),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: AppColors.border.withOpacity(0.5)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryLight,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    coupon["code"]!,
                                    style: const TextStyle(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  coupon["desc"]!,
                                  style: const TextStyle(fontSize: 12, color: AppColors.textLight),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: coupon["code"]!));
                              if (sheetCtx.mounted) {
                                Navigator.pop(sheetCtx);
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text("Coupon code '${coupon["code"]}' copied!"),
                                    backgroundColor: AppColors.primary,
                                  ),
                                );
                              }
                            },
                            child: const Text("COPY", style: TextStyle(fontWeight: FontWeight.bold)),
                           ),
                         ],
                       ),
                     ),
                   );
                 }).toList(),
               ],
             ),
           ),
        );
       },
     );
  }

  void _showReferEarnDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text("Refer & Earn", style: TextStyle(fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.card_giftcard, size: 60, color: Colors.orange),
              const SizedBox(height: 16),
              const Text(
                "Refer your friends and earn ₹100 inside Sabzee Coins for each referral!",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.textDark),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      "SABZEE9876",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, letterSpacing: 1.2),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 20, color: AppColors.primary),
                      onPressed: () {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("Referral code copied to clipboard!"), backgroundColor: AppColors.primary),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel", style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Referral link shared successfully!"), backgroundColor: AppColors.primary),
                );
              },
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text("Share"),
            ),
          ],
        );
      },
    );
  }

  void _showHelpSupportDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text("Help & Support", style: TextStyle(fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.phone, color: AppColors.primary),
                title: const Text("Call Customer Support"),
                subtitle: const Text("+91 98765 43210"),
                onTap: () async {
                  Navigator.pop(context);
                  final Uri callUri = Uri.parse("tel:+919876543210");
                  try {
                    await launchUrl(callUri);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Calling customer support (+91 98765 43210)...")),
                      );
                    }
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline, color: AppColors.primary),
                title: const Text("WhatsApp Chat Support"),
                subtitle: const Text("Instant resolution"),
                onTap: () async {
                  Navigator.pop(context);
                  final Uri waUri = Uri.parse("https://wa.me/919876543210?text=Hello%20Sabzee%20Support%2C%20I%20need%20assistance.");
                  try {
                    await launchUrl(waUri, mode: LaunchMode.externalApplication);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Could not launch WhatsApp.")),
                      );
                    }
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.email_outlined, color: AppColors.primary),
                title: const Text("Email Support"),
                subtitle: const Text("support@sabzeewala.com"),
                onTap: () async {
                  Navigator.pop(context);
                  final Uri emailUri = Uri.parse("mailto:support@sabzeewala.com?subject=Customer%20Support%20Inquiry");
                  try {
                    await launchUrl(emailUri);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Opening email app...")),
                      );
                    }
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Close", style: TextStyle(color: Colors.grey)),
            ),
          ],
        );
      },
    );
  }

  void _showSettingsDialog(BuildContext context) {
    bool notifsEnabled = _pushNotificationsEnabled;
    bool whatsappEnabled = _whatsappUpdatesEnabled;

    final appState = Provider.of<AppState>(context, listen: false);

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Text("Settings", style: TextStyle(fontWeight: FontWeight.bold)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SwitchListTile(
                      title: const Text("Push Notifications", style: TextStyle(fontSize: 14)),
                      activeThumbColor: AppColors.primary,
                      value: notifsEnabled,
                      onChanged: (val) async {
                        setDialogState(() {
                          notifsEnabled = val;
                        });
                        if (mounted) {
                          setState(() => _pushNotificationsEnabled = val);
                        }
                        try {
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setBool(_pushEnabledPrefKey, val);
                        } catch (_) {}
                      },
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text("WhatsApp Updates", style: TextStyle(fontSize: 14)),
                      activeThumbColor: AppColors.primary,
                      value: whatsappEnabled,
                      onChanged: (val) async {
                        setDialogState(() {
                          whatsappEnabled = val;
                        });
                        if (mounted) {
                          setState(() => _whatsappUpdatesEnabled = val);
                        }
                        try {
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setBool(_whatsappEnabledPrefKey, val);
                        } catch (_) {}
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined, color: AppColors.primary, size: 20),
                      title: const Text("Privacy Policy", style: TextStyle(fontSize: 14)),
                      trailing: const Icon(Icons.open_in_new, size: 16, color: Colors.grey),
                      onTap: () async {
                        final uri = Uri.parse("https://sabzeeewala.netlify.app/privacy-policy");
                        try {
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Opening Privacy Policy...")),
                            );
                          }
                        }
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.delete_forever_outlined, color: Colors.red, size: 20),
                      title: const Text("Delete Account", style: TextStyle(fontSize: 14, color: Colors.red, fontWeight: FontWeight.w600)),
                      subtitle: const Text("Permanently erase account & data", style: TextStyle(fontSize: 11, color: Colors.grey)),
                      onTap: () {
                        Navigator.pop(context);
                        _showDeleteAccountDialog(context, appState);
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      title: const Text("App Version", style: TextStyle(fontSize: 14)),
                      trailing: Text(_appVersionLabel, style: const TextStyle(color: AppColors.textLight)),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("Done", style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showDeleteAccountDialog(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      builder: (ctx) {
        bool isDeleting = false;
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.red, size: 26),
                  SizedBox(width: 8),
                  Text("Delete Account?", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Are you sure you want to permanently delete your account?",
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    "• Your profile, phone number, and name will be deleted.\n"
                    "• All saved delivery addresses and cart data will be wiped.\n"
                    "• Any remaining wallet balance or coins will be forfeited.\n"
                    "• This action cannot be undone.",
                    style: TextStyle(fontSize: 12.5, color: Colors.black87, height: 1.5),
                  ),
                  if (isDeleting) ...[
                    const SizedBox(height: 16),
                    const Center(
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.red),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isDeleting ? null : () => Navigator.pop(dialogCtx),
                  child: const Text("Cancel", style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  onPressed: isDeleting
                      ? null
                      : () async {
                          final navigator = Navigator.of(context);
                          final messenger = ScaffoldMessenger.of(context);
                          setDialogState(() {
                            isDeleting = true;
                          });
                          final bool deleted = await appState.deleteAccount();
                          if (ctx.mounted) {
                            if (deleted) {
                              Navigator.pop(ctx);
                              navigator.pushNamedAndRemoveUntil('/login', (route) => false);
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text("Your account and data have been successfully deleted."),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            } else {
                              setDialogState(() {
                                isDeleting = false;
                              });
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text("Unable to delete account right now. Please try again."),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text("Delete Permanently"),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
