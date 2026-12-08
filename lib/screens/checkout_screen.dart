import 'dart:async';
import 'package:flutter/material.dart';
import '../utils/smooth_route.dart';
import 'package:provider/provider.dart';
import '../constants/colors.dart';
import '../providers/app_state.dart';
import 'address_screen.dart';
import 'category_screen.dart';
import 'order_confirmation_screen.dart';
import '../services/supabase_service.dart';
import '../services/cashfree_service.dart';
import '../widgets/product_image.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  String _selectedPaymentMethod = "upi";
  final TextEditingController _instructionsController = TextEditingController();
  bool _isPlacingOrder = false;

  @override
  void initState() {
    super.initState();
    SupabaseService().updateUserActivity('checkout');
    CashfreeService().init();
  }

  @override
  void dispose() {
    _instructionsController.dispose();
    super.dispose();
  }

  Future<bool> _showExitCheckoutDialog(BuildContext context) async {
    final bool? shouldExit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.shopping_bag_outlined, color: AppColors.primary, size: 24),
            SizedBox(width: 8),
            Text(
              "Leave Checkout?",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ],
        ),
        content: const Text(
          "Are you sure you want to exit checkout?\n\nDon't worry, all items are saved in your cart and you can complete your order anytime.",
          style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textDark),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              side: BorderSide(color: Colors.grey.shade300),
            ),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              "Stay on Checkout",
              style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textDark),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              "Yes, Leave",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    return shouldExit ?? false;
  }

  Future<bool> _showCancelPaymentDialog(BuildContext context) async {
    final bool? shouldCancel = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 26),
            SizedBox(width: 8),
            Text(
              "Discard Payment?",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ],
        ),
        content: const Text(
          "Are you sure you want to cancel this payment transaction?\n\nYour order has not been placed yet, and all items will remain safely in your cart.",
          style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textDark),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              side: BorderSide(color: Colors.grey.shade300),
            ),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              "Continue Payment",
              style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              "Yes, Discard",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (shouldCancel == true && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      return true;
    }
    return false;
  }

  BoxDecoration get _cardDecoration => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE4ECE4), width: 1.1),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      );

  Widget _buildCardHeader({
    required IconData icon,
    required String title,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(icon, size: 18, color: AppColors.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textDark,
              letterSpacing: -0.2,
            ),
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  String _paymentMethodLabel(AppState appState, double total) {
    if (total <= 0 && appState.useWallet) return 'Sabzee Wallet';
    switch (_selectedPaymentMethod) {
      case 'upi':
        return 'UPI Payment';
      case 'card':
        return 'Card / NetBanking';
      default:
        return 'Cash on Delivery';
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final activeAddress = appState.selectedAddress;
    final double couponDiscount = appState.couponDiscount;
    final double finalPayTotal = appState.cartTotal;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final bool shouldExit = await _showExitCheckoutDialog(context);
        if (shouldExit && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textDark),
            onPressed: () async {
              final bool shouldExit = await _showExitCheckoutDialog(context);
              if (shouldExit && context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Checkout',
                style: TextStyle(
                  color: AppColors.textDark,
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                  letterSpacing: -0.2,
                ),
              ),
              Text(
                '${appState.cartCount} ${appState.cartCount == 1 ? 'item' : 'items'} in your bag',
                style: const TextStyle(
                  color: AppColors.textLight,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          actions: [
            Container(
              margin: const EdgeInsets.only(right: 14),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_user_rounded, size: 14, color: AppColors.primary),
                  SizedBox(width: 4),
                  Text(
                    '100% Safe',
                    style: TextStyle(
                      color: AppColors.primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0.5,
          iconTheme: const IconThemeData(color: AppColors.textDark),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 1. Delivery Address Card
                        activeAddress == null
                            ? Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.red.shade200,
                                    width: 1.3,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.red.withValues(alpha: 0.05),
                                      blurRadius: 14,
                                      offset: const Offset(0, 5),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildCardHeader(
                                      icon: Icons.location_off_rounded,
                                      title: 'Delivery Address',
                                    ),
                                    const SizedBox(height: 12),
                                    Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: Colors.red.shade50,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Row(
                                        children: [
                                          Icon(Icons.error_outline_rounded,
                                              color: Colors.redAccent, size: 20),
                                          SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              'No delivery address selected yet. Please add or choose an address.',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: Colors.redAccent,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    ElevatedButton.icon(
                                      onPressed: () {
                                        Navigator.push(
                                          context,
                                          smoothRoute(const AddressScreen()),
                                        );
                                      },
                                      icon: const Icon(Icons.add_location_alt_rounded,
                                          size: 18),
                                      label: const Text(
                                        'Select or Add Address',
                                        style: TextStyle(fontWeight: FontWeight.bold),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.primary,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Container(
                                padding: const EdgeInsets.all(18),
                                decoration: _cardDecoration,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildCardHeader(
                                      icon: Icons.location_on_rounded,
                                      title: 'Delivery Address',
                                      trailing: OutlinedButton.icon(
                                        onPressed: () {
                                          Navigator.push(
                                            context,
                                            smoothRoute(const AddressScreen()),
                                          );
                                        },
                                        icon: const Icon(Icons.edit_location_alt_outlined,
                                            size: 15),
                                        label: const Text(
                                          'Change',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: AppColors.primary,
                                          side: BorderSide(
                                            color: AppColors.primary.withValues(alpha: 0.35),
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF8FBF8),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: const Color(0xFFE3EEE3),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 9, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: AppColors.primaryLight,
                                                  borderRadius: BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  activeAddress.title.toUpperCase(),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 11,
                                                    color: AppColors.primary,
                                                    letterSpacing: 0.4,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  activeAddress.fullName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14,
                                                    color: AppColors.textDark,
                                                  ),
                                                ),
                                              ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 8, vertical: 3),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(
                                                    color: const Color(0xFFE0EBE0),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      appState.selectedDeliverySlot != null
                                                          ? Icons.schedule_rounded
                                                          : Icons.bolt_rounded,
                                                      size: 13,
                                                      color: AppColors.primary,
                                                    ),
                                                    const SizedBox(width: 2),
                                                    Text(
                                                      appState.selectedDeliverySlot != null
                                                          ? 'Scheduled'
                                                          : '10-14 mins',
                                                      style: const TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.w700,
                                                        color: AppColors.primary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (appState.selectedDeliverySlot != null) ...[
                                            const SizedBox(height: 6),
                                            Text(
                                              'Slot: ${appState.selectedDeliverySlot}',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.primary,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 8),
                                          Text(
                                            activeAddress.addressLine,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: AppColors.textDark,
                                              height: 1.4,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${activeAddress.city} - ${activeAddress.pinCode}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.textLight,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        const SizedBox(height: 14),

                        // 2. Order Summary Card (Items + Add More + Delivery Instructions)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: _cardDecoration,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCardHeader(
                                icon: Icons.shopping_bag_rounded,
                                title: 'Order Summary',
                                trailing: TextButton.icon(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      smoothRoute(const CategoryScreen()),
                                    );
                                  },
                                  icon: const Icon(Icons.add_shopping_cart_rounded,
                                      size: 15),
                                  label: const Text(
                                    '+ Add items',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.primary,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ),
                              if (appState.cartItems.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                ...List.generate(appState.cartItems.length, (idx) {
                                  final item = appState.cartItems[idx];
                                  final bool hasDiscount = item.originalPrice > item.price;
                                  return Column(
                                    children: [
                                      if (idx > 0)
                                        const Padding(
                                          padding: EdgeInsets.symmetric(vertical: 10),
                                          child: Divider(
                                            height: 1,
                                            color: Color(0xFFEDF2ED),
                                          ),
                                        ),
                                      Row(
                                        children: [
                                          Container(
                                            width: 52,
                                            height: 52,
                                            padding: const EdgeInsets.all(4),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF6FAF6),
                                              borderRadius: BorderRadius.circular(12),
                                              border: Border.all(
                                                color: const Color(0xFFE3EEE3),
                                              ),
                                            ),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(8),
                                              child: ProductImage(
                                                imageUrl: item.product.imageUrl,
                                                width: 44,
                                                height: 44,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.product.name,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.textDark,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  crossAxisAlignment:
                                                      WrapCrossAlignment.center,
                                                  children: [
                                                    Text(
                                                      item.selectedUnit,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: AppColors.textLight,
                                                        fontWeight: FontWeight.w500,
                                                      ),
                                                    ),
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(
                                                          horizontal: 7, vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: AppColors.primaryLight,
                                                        borderRadius:
                                                            BorderRadius.circular(6),
                                                      ),
                                                      child: Text(
                                                        'Qty: ${item.quantity}',
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                          fontWeight: FontWeight.w800,
                                                          color: AppColors.primary,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                '₹${item.totalProductPrice.toStringAsFixed(0)}',
                                                style: const TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.textDark,
                                                ),
                                              ),
                                              if (hasDiscount)
                                                Text(
                                                  '₹${(item.originalPrice * item.quantity).toStringAsFixed(0)}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.grey.shade500,
                                                    decoration:
                                                        TextDecoration.lineThrough,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                }),
                              ] else ...[
                                const SizedBox(height: 12),
                                Text(
                                  'No items currently in cart.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Divider(height: 1, color: Color(0xFFEDF2ED)),
                              ),
                              TextField(
                                controller: _instructionsController,
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(
                                    Icons.edit_note_rounded,
                                    color: AppColors.primary,
                                    size: 20,
                                  ),
                                  hintText:
                                      'Add delivery instructions (e.g. Leave at gate, Ring bell)...',
                                  hintStyle: TextStyle(
                                    color: Colors.grey.shade400,
                                    fontSize: 12.5,
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 12),
                                  filled: true,
                                  fillColor: const Color(0xFFF8FBF8),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFE0EBE0),
                                      width: 1.1,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(
                                      color: AppColors.primary,
                                      width: 1.3,
                                    ),
                                  ),
                                ),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Offers & Coupons Card
                        if (appState.coupons.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: _cardDecoration,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildCardHeader(
                                  icon: Icons.local_offer_rounded,
                                  title: 'Offers & Coupons',
                                ),
                                const SizedBox(height: 12),
                                ...appState.coupons
                                    .where((c) => c.status.toLowerCase() == 'active')
                                    .map((coupon) {
                                  final discountVal = coupon.isFreeDelivery
                                      ? appState.activeDeliveryFee
                                      : (coupon.code.toUpperCase() == 'HDFC150'
                                          ? ((appState.cartSubtotal * 0.10).roundToDouble() > 150.0
                                              ? 150.0
                                              : (appState.cartSubtotal * 0.10).roundToDouble())
                                          : (coupon.discountPercent > 0
                                              ? (appState.cartSubtotal *
                                                      coupon.discountPercent)
                                                  .roundToDouble()
                                              : coupon.discountAmount));
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8.0),
                                    child: _buildCouponCard(
                                      code: coupon.code,
                                      title: coupon.title,
                                      desc: coupon.desc,
                                      minAmount: coupon.minAmount,
                                      discountValue: discountVal,
                                      currentSubtotal: appState.cartSubtotal,
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        // Sabzee Wallet Card
                        if (appState.walletBalance > 0) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 14),
                            decoration: _cardDecoration,
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryLight,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.account_balance_wallet_rounded,
                                    color: AppColors.primary,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Pay with Sabzee Wallet',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14.5,
                                          color: AppColors.textDark,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Available balance: ₹${appState.walletBalance.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textLight,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: appState.useWallet,
                                  activeColor: AppColors.primary,
                                  onChanged: (val) {
                                    appState.toggleUseWallet();
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        // 3. Bill Details Card
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: _cardDecoration,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCardHeader(
                                icon: Icons.receipt_long_rounded,
                                title: 'Bill Details',
                              ),
                              const SizedBox(height: 14),
                              _buildSummaryRow(
                                'Item Total',
                                '₹${appState.cartSubtotal.toStringAsFixed(0)}',
                              ),
                              const SizedBox(height: 9),
                              _buildSummaryRow(
                                'Delivery Fee',
                                appState.isDeliveryFree
                                    ? 'FREE'
                                    : '₹${appState.deliveryFee.toStringAsFixed(0)}',
                                isDiscount: appState.isDeliveryFree,
                              ),
                              if (appState.packagingFee > 0) ...[
                                const SizedBox(height: 9),
                                _buildSummaryRow(
                                  'Packaging Fee',
                                  appState.isHandlingFree
                                      ? 'FREE'
                                      : '₹${appState.packagingFee.toStringAsFixed(0)}',
                                  isDiscount: appState.isHandlingFree,
                                ),
                              ],
                              const SizedBox(height: 9),
                              _buildSummaryRow(
                                'Product Handling',
                                '₹${appState.handlingCharge.toStringAsFixed(0)}',
                              ),
                              if (couponDiscount > 0) ...[
                                const SizedBox(height: 9),
                                _buildSummaryRow(
                                  'Coupon Discount',
                                  '-₹${couponDiscount.toStringAsFixed(0)}',
                                  isDiscount: true,
                                ),
                              ],
                              if (appState.walletDeduction > 0) ...[
                                const SizedBox(height: 9),
                                _buildSummaryRow(
                                  'Wallet Deduction',
                                  '-₹${appState.walletDeduction.toStringAsFixed(0)}',
                                  isDiscount: true,
                                ),
                              ],
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Divider(
                                  height: 1,
                                  color: Color(0xFFE6EFE6),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3FAF4),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppColors.primary.withValues(alpha: 0.16),
                                  ),
                                ),
                                child: _buildSummaryRow(
                                  'To Pay',
                                  '₹${finalPayTotal.toStringAsFixed(0)}',
                                  isTotal: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 8, horizontal: 12),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.celebration_rounded,
                                      size: 16,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Yay! You saved ₹${appState.totalSavings.toStringAsFixed(0)} on this order',
                                        style: const TextStyle(
                                          color: AppColors.primary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 4. Payment Method Card
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: _cardDecoration,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCardHeader(
                                icon: Icons.payments_outlined,
                                title: 'Payment Method',
                                trailing: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock_outline_rounded,
                                        size: 13, color: AppColors.textLight),
                                    SizedBox(width: 3),
                                    Text(
                                      'Cashfree',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textLight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              _buildPaymentRadioTile(
                                value: 'upi',
                                title: 'UPI (GPay, PhonePe, Paytm)',
                                subtitle: 'Instant checkout with any UPI app',
                                icon: Icons.qr_code_scanner_rounded,
                              ),
                              const SizedBox(height: 10),
                              _buildPaymentRadioTile(
                                value: 'card',
                                title: 'Credit / Debit Card',
                                subtitle: 'Visa, Mastercard, RuPay & NetBanking',
                                icon: Icons.credit_card_rounded,
                              ),
                              const SizedBox(height: 10),
                              _buildPaymentRadioTile(
                                value: 'cod',
                                title: 'Cash on Delivery',
                                subtitle: 'Pay cash or UPI at your doorstep',
                                icon: Icons.money_rounded,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // 5. Sticky Bottom Place Order Section
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(
                  top: BorderSide(color: Color(0xFFE4ECE4), width: 1),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 16,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Row(
                        children: [
                          Flexible(
                            flex: 4,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _paymentMethodLabel(appState, finalPayTotal),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textLight,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '₹${finalPayTotal.toStringAsFixed(0)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.textDark,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 6,
                            child: ElevatedButton(
                              onPressed: _isPlacingOrder
                                  ? null
                                  : () async {
                                      if (appState.cartItems.isEmpty) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                                "Your cart is empty! Please add items to order."),
                                            backgroundColor: Colors.orange,
                                          ),
                                        );
                                        return;
                                      }

                                      // Enforce confirmed delivery address before checkout or gateway
                                      final activeAddress =
                                          appState.selectedAddress ??
                                              (appState.addresses.isNotEmpty
                                                  ? appState.addresses.first
                                                  : null);
                                      if (activeAddress == null ||
                                          activeAddress.addressLine
                                              .trim()
                                              .isEmpty) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                                "Please select or add a delivery address to proceed."),
                                            backgroundColor: Colors.orange,
                                            duration: Duration(seconds: 3),
                                          ),
                                        );
                                        Navigator.push(
                                          context,
                                          smoothRoute(const AddressScreen()),
                                        );
                                        return;
                                      }

                                      setState(() => _isPlacingOrder = true);
                                      try {
                                        BuildContext? loadingDialogContext;
                                        showDialog(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (dialogCtx) {
                                            loadingDialogContext = dialogCtx;
                                            return const Center(
                                              child: CircularProgressIndicator(
                                                valueColor:
                                                    AlwaysStoppedAnimation<Color>(
                                                        AppColors.primary),
                                              ),
                                            );
                                          },
                                        );

                                        final String? validationError =
                                            await appState
                                                .validateCartAndCheckout();

                                        if (loadingDialogContext != null &&
                                            loadingDialogContext!.mounted) {
                                          Navigator.pop(loadingDialogContext!);
                                        } else if (context.mounted) {
                                          Navigator.pop(context); // Dismiss loading
                                        }

                                        if (validationError != null) {
                                          if (context.mounted) {
                                            showDialog(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            16)),
                                                title: const Row(
                                                  children: [
                                                    Icon(
                                                        Icons
                                                            .warning_amber_rounded,
                                                        color: Colors.orange,
                                                        size: 28),
                                                    SizedBox(width: 8),
                                                    Text("Item Unavailable",
                                                        style: TextStyle(
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            fontSize: 18)),
                                                  ],
                                                ),
                                                content: Text(
                                                  validationError,
                                                  style: const TextStyle(
                                                      fontSize: 14,
                                                      height: 1.4),
                                                ),
                                                actions: [
                                                  ElevatedButton(
                                                    style: ElevatedButton
                                                        .styleFrom(
                                                      backgroundColor:
                                                          AppColors.primary,
                                                      shape:
                                                          RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          8)),
                                                    ),
                                                    onPressed: () {
                                                      Navigator.pop(ctx);
                                                      if (appState.cartItems.isEmpty && context.mounted) {
                                                        Navigator.pop(context);
                                                      }
                                                    },
                                                    child: const Text(
                                                      "Update Cart",
                                                      style: TextStyle(
                                                        color: Colors.white,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }
                                          return;
                                        }

                                        if (!context.mounted ||
                                            appState.cartItems.isEmpty) {
                                          return;
                                        }

                                        final double livePayTotal =
                                            appState.cartTotal;

                                        if (livePayTotal <= 0 &&
                                            appState.useWallet) {
                                          final ok = await appState.placeOrderAndSync(
                                            'wallet',
                                            instructions:
                                                _instructionsController.text
                                                    .trim(),
                                            customAmount: 0.0,
                                          );
                                          if (!context.mounted) return;
                                          if (!ok) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('Could not submit order to server. Please check internet & retry.'),
                                                backgroundColor: Colors.redAccent,
                                              ),
                                            );
                                            return;
                                          }
                                          Navigator.pushReplacement(
                                            context,
                                            smoothRoute(
                                                const OrderConfirmationScreen()),
                                          );
                                        } else if (_selectedPaymentMethod ==
                                            'cod') {
                                          final ok = await appState.placeOrderAndSync(
                                            _selectedPaymentMethod,
                                            instructions:
                                                _instructionsController.text
                                                    .trim(),
                                            customAmount: livePayTotal,
                                          );
                                          if (!context.mounted) return;
                                          if (!ok) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('Could not submit order to server. Please check internet & retry.'),
                                                backgroundColor: Colors.redAccent,
                                              ),
                                            );
                                            return;
                                          }
                                          Navigator.pushReplacement(
                                            context,
                                            smoothRoute(
                                                const OrderConfirmationScreen()),
                                          );
                                        } else {
                                          final unresolved = await appState
                                              .inspectUnresolvedPendingOnlineOrder();
                                          if (!context.mounted) return;
                                          if (unresolved != null &&
                                              unresolved['status'] == 'paid') {
                                            Navigator.pushReplacement(
                                              context,
                                              smoothRoute(
                                                  const OrderConfirmationScreen()),
                                            );
                                            return;
                                          }
                                          String? resumeOrderId;
                                          if (unresolved != null &&
                                              unresolved['status'] == 'pending') {
                                            final pendingId =
                                                unresolved['orderId']?.toString();
                                            final double? pendingAmt =
                                                unresolved['amount'] as double?;
                                            if (pendingId != null &&
                                                pendingId.isNotEmpty) {
                                              final bool sameTotal =
                                                  pendingAmt == null ||
                                                      (pendingAmt - livePayTotal)
                                                              .abs() <
                                                          1.0;
                                              if (sameTotal) {
                                                resumeOrderId = pendingId;
                                              }
                                            }
                                          }
                                          await _showPaymentGateway(
                                            context,
                                            appState,
                                            livePayTotal,
                                            resumePendingOrderId: resumeOrderId,
                                          );
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(
                                              () => _isPlacingOrder = false);
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                minimumSize: const Size.fromHeight(52),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 18),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: _isPlacingOrder
                                  ? const SizedBox(
                                      height: 22,
                                      width: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                                Colors.white),
                                      ),
                                    )
                                  : const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            'Place Order',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        SizedBox(width: 8),
                                        Icon(Icons.arrow_forward_rounded,
                                            size: 18),
                                      ],
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryRow(String label, String value, {bool isTotal = false, bool isDiscount = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isTotal ? 15 : 13.5,
              fontWeight: isTotal ? FontWeight.w800 : FontWeight.w500,
              color: isTotal
                  ? AppColors.textDark
                  : (isDiscount ? AppColors.primary : AppColors.textLight),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value,
          style: TextStyle(
            fontSize: isTotal ? 17.5 : 13.5,
            fontWeight: isTotal ? FontWeight.w900 : FontWeight.w700,
            color: isDiscount
                ? AppColors.primary
                : (isTotal ? AppColors.primary : AppColors.textDark),
          ),
        ),
      ],
    );
  }

  Widget _buildPaymentRadioTile({
    required String value,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final bool isSelected = _selectedPaymentMethod == value;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          setState(() {
            _selectedPaymentMethod = value;
          });
        },
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.primaryLight.withValues(alpha: 0.65)
                : const Color(0xFFF8FBF8),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? AppColors.primary : const Color(0xFFE3ECE3),
              width: isSelected ? 1.6 : 1.1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.primary : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected
                        ? AppColors.primary
                        : const Color(0xFFE0EAE0),
                  ),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: isSelected ? Colors.white : AppColors.textLight,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? AppColors.primary
                            : AppColors.textDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textLight,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: isSelected ? AppColors.primary : Colors.grey.shade400,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCouponCard({
    required String code,
    required String title,
    required String desc,
    required double minAmount,
    required double discountValue,
    required double currentSubtotal,
  }) {
    final appState = Provider.of<AppState>(context);
    final bool isUnlocked = currentSubtotal >= minAmount;
    final bool isApplied = appState.appliedCouponCode == code;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: isApplied ? AppColors.primaryLight : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isApplied 
              ? AppColors.primary 
              : AppColors.border.withOpacity(0.5), 
          width: isApplied ? 1.5 : 1
        ),
      ),
      child: InkWell(
        onTap: isUnlocked
            ? () {
                if (isApplied) {
                  appState.removeCoupon();
                } else {
                  appState.applyCoupon(code);
                }
              }
            : null,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isUnlocked 
                      ? (isApplied ? AppColors.primary : AppColors.primary.withOpacity(0.1))
                      : Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isUnlocked ? AppColors.primary : Colors.grey.shade300,
                    style: BorderStyle.solid,
                  ),
                ),
                child: Text(
                  code,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: isUnlocked
                        ? (isApplied ? Colors.white : AppColors.primary)
                        : Colors.grey.shade500,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: isUnlocked ? AppColors.textDark : Colors.grey.shade400,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      desc,
                      style: TextStyle(
                        fontSize: 11,
                        color: isUnlocked ? AppColors.textLight : Colors.grey.shade400,
                      ),
                    ),
                    if (!isUnlocked) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Add ₹${(minAmount - currentSubtotal).toStringAsFixed(0)} more to unlock',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.orange,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (isUnlocked)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: isApplied ? AppColors.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.primary, width: 1.2),
                  ),
                  child: Text(
                    isApplied ? 'Applied' : 'Apply',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isApplied ? Colors.white : AppColors.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showPaymentGateway(
    BuildContext context,
    AppState appState,
    double total, {
    String? resumePendingOrderId,
  }) {
    final String phone = appState.userMobile ?? '9999999999';
    final String name = appState.userName.isNotEmpty ? appState.userName : 'Sabzee Customer';
    final String instructions = _instructionsController.text.trim();

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (BuildContext modalContext) {
        return _CashfreePaymentSheet(
          appState: appState,
          total: total,
          paymentMethod: _selectedPaymentMethod,
          customerPhone: phone,
          customerName: name,
          instructions: instructions,
          initialPendingOrderId: resumePendingOrderId,
          buildUpiContent: (onPay, amt, onCancel) =>
              _buildUPIGatewayContent(onPay, amt, onCancel: onCancel),
          buildCardContent: (onPay, amt, onCancel) =>
              _buildCardGatewayContent(onPay, amt, onCancel: onCancel),
          onConfirmed: (verifiedOrderId) {
            if (!mounted) return;
            appState.placeOrder(
              _selectedPaymentMethod,
              instructions: instructions,
              customAmount: total,
              customOrderId: verifiedOrderId,
            );
            Navigator.of(context, rootNavigator: true).pop();
            Navigator.pushReplacement(
              context,
              smoothRoute(const OrderConfirmationScreen()),
            );
          },
          onRequestDiscard: () => _showCancelPaymentDialog(modalContext),
        );
      },
    );
  }

  Widget _buildUPIGatewayContent(
    Function([String?]) onPay,
    double total, {
    VoidCallback? onCancel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          "Pay via UPI App",
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textDark),
        ),
        const SizedBox(height: 4),
        Text(
          "Tap your installed app to pay directly via UPI Intent:",
          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 14),
        _buildUPIAppTile(
          "Google Pay",
          "gpay",
          () => onPay("com.google.android.apps.nbu.paisa.user"),
        ),
        const SizedBox(height: 10),
        _buildUPIAppTile(
          "PhonePe",
          "phonepe",
          () => onPay("com.phonepe.app"),
        ),
        const SizedBox(height: 10),
        _buildUPIAppTile(
          "Paytm UPI",
          "paytm",
          () => onPay("net.one97.paytm"),
        ),
        const SizedBox(height: 10),
        _buildUPIAppTile(
          "Other UPI Apps (BHIM, CRED, etc.)",
          "other",
          () => onPay(null),
        ),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          onPressed: () => onPay(null),
          icon: const Icon(Icons.flash_on, size: 18),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          label: Text(
            "Pay ₹${total.toStringAsFixed(0)} via Any UPI App",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onCancel ?? () => _showCancelPaymentDialog(context),
          icon: const Icon(Icons.arrow_back_rounded, size: 16, color: AppColors.textDark),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textDark,
            side: BorderSide(color: Colors.grey.shade300, width: 1.2),
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          label: const Text(
            "Cancel & Choose Other Payment Method",
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.shield, size: 14, color: AppColors.primary),
            SizedBox(width: 4),
            Flexible(
              child: Text(
                "Direct UPI Intent • 256-Bit Encrypted & PCI-DSS Compliant",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: AppColors.textLight, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildUPIAppTile(String name, String app, VoidCallback onTap) {
    Color iconColor;
    IconData iconData;
    String subtitle;
    if (app == 'gpay') {
      iconColor = const Color(0xFF1A73E8);
      iconData = Icons.account_balance_wallet_rounded;
      subtitle = 'Direct payment with Google Pay';
    } else if (app == 'phonepe') {
      iconColor = const Color(0xFF5F259F);
      iconData = Icons.flash_on_rounded;
      subtitle = 'Direct payment with PhonePe';
    } else if (app == 'paytm') {
      iconColor = const Color(0xFF002E6E);
      iconData = Icons.account_balance_rounded;
      subtitle = 'Direct payment with Paytm UPI';
    } else {
      iconColor = AppColors.primary;
      iconData = Icons.apps_rounded;
      subtitle = 'Choose from all installed UPI apps';
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            border: Border.all(color: Colors.grey.shade200, width: 1.2),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(iconData, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: AppColors.textDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardGatewayContent(
    VoidCallback onPay,
    double total, {
    VoidCallback? onCancel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          "Credit / Debit Card & NetBanking",
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textDark),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.credit_card, color: AppColors.primary, size: 24),
                  const SizedBox(width: 10),
                  Text(
                    "Visa, Mastercard, RuPay & More",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey.shade800),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                "You will be redirected to the secure Cashfree checkout to enter card details and complete bank OTP authentication safely.",
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: onPay,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: Text(
            "Proceed to Pay ₹${total.toStringAsFixed(0)}",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onCancel ?? () => _showCancelPaymentDialog(context),
          icon: const Icon(Icons.arrow_back_rounded, size: 16, color: AppColors.textDark),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textDark,
            side: BorderSide(color: Colors.grey.shade300, width: 1.2),
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          label: const Text(
            "Cancel & Choose Other Payment Method",
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock, size: 14, color: AppColors.primary),
            SizedBox(width: 4),
            Text(
              "RBI Tokenization & PCI-DSS Compliant",
              style: TextStyle(fontSize: 11, color: AppColors.textLight, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ],
    );
  }
}

enum _PaymentSheetStage {
  chooseMethod,
  launching,
  verifying,
  pending,
  cancelled,
  failed,
  expired,
}

class _CashfreePaymentSheet extends StatefulWidget {
  final AppState appState;
  final double total;
  final String paymentMethod;
  final String customerPhone;
  final String customerName;
  final String instructions;
  final String? initialPendingOrderId;
  final Widget Function(Function([String?]) onPay, double total, VoidCallback onCancel) buildUpiContent;
  final Widget Function(VoidCallback onPay, double total, VoidCallback onCancel) buildCardContent;
  final void Function(String verifiedOrderId) onConfirmed;
  final Future<bool> Function() onRequestDiscard;

  const _CashfreePaymentSheet({
    required this.appState,
    required this.total,
    required this.paymentMethod,
    required this.customerPhone,
    required this.customerName,
    required this.instructions,
    this.initialPendingOrderId,
    required this.buildUpiContent,
    required this.buildCardContent,
    required this.onConfirmed,
    required this.onRequestDiscard,
  });

  @override
  State<_CashfreePaymentSheet> createState() => _CashfreePaymentSheetState();
}

class _CashfreePaymentSheetState extends State<_CashfreePaymentSheet>
    with WidgetsBindingObserver {
  _PaymentSheetStage _stage = _PaymentSheetStage.chooseMethod;
  String _statusText = 'Initializing secure connection...';
  String _detailMessage = '';

  String? _activeOrderId;
  String? _paymentSessionId;
  CFEnvironment? _environment;
  double? _sessionTotal;
  String? _lastUpiAppPackage;

  bool _awaitingGatewayResult = false;
  bool _verificationInFlight = false;
  bool _orderConfirmed = false;
  Timer? _resumeGraceTimer;
  Timer? _pendingPollTimer;
  int _pendingPollCount = 0;
  static const int _maxPendingPolls = 12;
  bool _queuedSdkSuccess = false;
  bool _hasQueuedSdkFailure = false;
  String? _queuedSdkErrorCode;
  String? _queuedSdkErrorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final pendingOrder = widget.initialPendingOrderId;
    if (pendingOrder != null && pendingOrder.isNotEmpty) {
      _activeOrderId = pendingOrder;
      _sessionTotal = widget.total;
      _stage = _PaymentSheetStage.pending;
      _statusText = 'Unresolved Payment Found';
      _detailMessage =
          'A previous payment attempt is still awaiting confirmation. Checking its status now — please wait before starting a new payment.';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_orderConfirmed) {
          _verifyGatewayOutcome(orderId: pendingOrder, fromLifecycleResume: true);
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumeGraceTimer?.cancel();
    _pendingPollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingGatewayResult &&
        !_verificationInFlight &&
        !_orderConfirmed &&
        _activeOrderId != null) {
      // Allow Cashfree SDK ~700ms to deliver native ActivityResult first; if user returned manually, auto-verify.
      _resumeGraceTimer?.cancel();
      _resumeGraceTimer = Timer(const Duration(milliseconds: 700), () {
        if (!mounted || !_awaitingGatewayResult || _verificationInFlight || _orderConfirmed) {
          return;
        }
        _verifyGatewayOutcome(
          orderId: _activeOrderId!,
          fromLifecycleResume: true,
        );
      });
    }
  }

  bool _looksLikeCancellation(String? code, String? message) {
    final combined = '${code ?? ''} ${message ?? ''}'.toLowerCase();
    return combined.contains('cancel') ||
        combined.contains('dropped') ||
        combined.contains('abort') ||
        combined.contains('back');
  }

  Future<void> _launchPayment([String? upiAppPackage]) async {
    if (_stage == _PaymentSheetStage.launching ||
        _stage == _PaymentSheetStage.verifying ||
        _verificationInFlight ||
        _orderConfirmed) {
      return;
    }

    _resumeGraceTimer?.cancel();
    _pendingPollTimer?.cancel();
    _pendingPollCount = 0;
    _queuedSdkSuccess = false;
    _hasQueuedSdkFailure = false;
    setState(() {
      _stage = _PaymentSheetStage.launching;
      _statusText = upiAppPackage != null
          ? 'Opening UPI App...'
          : 'Connecting to Cashfree...';
      _detailMessage = '';
      _lastUpiAppPackage = upiAppPackage;
    });

    try {
      // Before retrying with an existing order reference, check if delayed payment actually settled on gateway
      if (_activeOrderId != null && _sessionTotal == widget.total) {
        final preCheck = await CashfreeService().verifyOrderPayment(
          orderId: _activeOrderId!,
          treatActiveAsCancelled: false,
          maxAttempts: 1,
        );
        if (!mounted) return;
        if (preCheck.isPaid) {
          _confirmVerifiedOrder(_activeOrderId!);
          return;
        }
        if (preCheck.status == PaymentVerificationStatus.expired) {
          _activeOrderId = null;
          _paymentSessionId = null;
          _environment = null;
        }
      }

      if (_activeOrderId == null ||
          _paymentSessionId == null ||
          _environment == null ||
          _sessionTotal != widget.total) {
        final String newOrderId =
            'SW${(DateTime.now().millisecondsSinceEpoch % 10000000000).toString().padLeft(10, '0')}';
        final sessionData = await CashfreeService().createOrderSession(
          orderId: newOrderId,
          orderAmount: widget.total,
          customerPhone: widget.customerPhone,
          customerName: widget.customerName,
        );
        if (!mounted) return;
        final String envStr = sessionData['environment'] as String? ?? 'SANDBOX';
        _activeOrderId = (sessionData['orderId'] as String?) ?? newOrderId;
        _paymentSessionId = sessionData['paymentSessionId'] as String;
        _environment = envStr == 'PRODUCTION' ? CFEnvironment.PRODUCTION : CFEnvironment.SANDBOX;
        _sessionTotal = widget.total;
        await widget.appState.preparePendingOnlineOrder(
          orderId: _activeOrderId!,
          paymentMethod: widget.paymentMethod,
          amount: widget.total,
          instructions: widget.instructions,
        );
        if (!mounted) return;
      }

      setState(() {
        _awaitingGatewayResult = true;
        _statusText = widget.paymentMethod == 'upi'
            ? 'Waiting for UPI Payment Confirmation...'
            : 'Opening Cashfree Secure Checkout...';
      });

      final String launchedOrderId = _activeOrderId!;
      await CashfreeService().startCheckout(
        orderId: launchedOrderId,
        paymentSessionId: _paymentSessionId!,
        environment: _environment!,
        paymentMethod: widget.paymentMethod,
        upiAppPackage: upiAppPackage,
        onSuccess: (callbackOrderId) {
          final String targetId = callbackOrderId.isNotEmpty ? callbackOrderId : launchedOrderId;
          _verifyGatewayOutcome(
            orderId: targetId,
            wasErrorCallback: false,
          );
        },
        onFailure: (message, failedOrderId) {
          final String targetId = (failedOrderId != null && failedOrderId.isNotEmpty)
              ? failedOrderId
              : launchedOrderId;
          _verifyGatewayOutcome(
            orderId: targetId,
            wasErrorCallback: true,
            sdkErrorCode: CashfreeService().lastErrorCode,
            sdkErrorMessage: message,
          );
        },
      );
    } catch (e) {
      debugPrint('[Cashfree Session Error]: $e');
      if (!mounted) return;
      setState(() {
        _awaitingGatewayResult = false;
        _stage = _PaymentSheetStage.failed;
        _statusText = 'Unable to Start Payment';
        _detailMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startPendingAutoPoll(String orderId) {
    _pendingPollTimer?.cancel();
    if (!mounted || _orderConfirmed || _pendingPollCount >= _maxPendingPolls) {
      return;
    }
    _pendingPollTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || _orderConfirmed || _stage != _PaymentSheetStage.pending) {
        return;
      }
      if (_verificationInFlight) {
        _startPendingAutoPoll(orderId);
        return;
      }
      _pendingPollCount++;
      _verifyGatewayOutcome(
        orderId: orderId,
        fromPendingAutoPoll: true,
      );
    });
  }

  Future<void> _verifyGatewayOutcome({
    required String orderId,
    bool wasErrorCallback = false,
    bool fromLifecycleResume = false,
    bool fromPendingAutoPoll = false,
    String? sdkErrorCode,
    String? sdkErrorMessage,
  }) async {
    _resumeGraceTimer?.cancel();
    if (!fromPendingAutoPoll) {
      _pendingPollTimer?.cancel();
    }
    _awaitingGatewayResult = false;
    if (!mounted || _orderConfirmed) return;

    if (_verificationInFlight) {
      if (!wasErrorCallback && !fromLifecycleResume && !fromPendingAutoPoll) {
        _queuedSdkSuccess = true;
        _hasQueuedSdkFailure = false;
      } else if (wasErrorCallback && !_queuedSdkSuccess) {
        _hasQueuedSdkFailure = true;
        _queuedSdkErrorCode = sdkErrorCode;
        _queuedSdkErrorMessage = sdkErrorMessage;
      }
      return;
    }

    if (!fromPendingAutoPoll) {
      setState(() {
        _verificationInFlight = true;
        _stage = _PaymentSheetStage.verifying;
        _statusText = 'Verifying Payment...';
        _detailMessage = 'Confirming actual transaction status with Cashfree server.';
      });
    } else {
      _verificationInFlight = true;
    }

    try {
      final bool looksCancelled =
          wasErrorCallback && _looksLikeCancellation(sdkErrorCode, sdkErrorMessage);
      final int attempts = fromPendingAutoPoll
          ? 1
          : (looksCancelled ? 1 : (fromLifecycleResume ? 2 : 3));
      final verification = await CashfreeService().verifyOrderPayment(
        orderId: orderId,
        sdkHintCode: sdkErrorCode,
        sdkHintMessage: sdkErrorMessage,
        treatActiveAsCancelled: looksCancelled,
        maxAttempts: attempts,
      );

      if (!mounted || _orderConfirmed) return;

      switch (verification.status) {
        case PaymentVerificationStatus.paid:
          _confirmVerifiedOrder(orderId);
          return;
        case PaymentVerificationStatus.cancelled:
          _pendingPollTimer?.cancel();
          unawaited(widget.appState.abandonPendingOnlineOrder(orderId));
          setState(() {
            _verificationInFlight = false;
            _activeOrderId = null;
            _paymentSessionId = null;
            _environment = null;
            _stage = _PaymentSheetStage.cancelled;
            _statusText = 'Payment Cancelled';
            _detailMessage =
                'Your payment was cancelled. Your order has not been placed and all items remain safely in your cart.';
          });
          return;
        case PaymentVerificationStatus.failed:
          _pendingPollTimer?.cancel();
          setState(() {
            _verificationInFlight = false;
            _stage = _PaymentSheetStage.failed;
            _statusText = 'Payment Failed';
            _detailMessage = verification.message;
          });
          return;
        case PaymentVerificationStatus.expired:
          _pendingPollTimer?.cancel();
          unawaited(widget.appState.abandonPendingOnlineOrder(orderId));
          setState(() {
            _verificationInFlight = false;
            _activeOrderId = null;
            _paymentSessionId = null;
            _environment = null;
            _stage = _PaymentSheetStage.expired;
            _statusText = 'Payment Session Expired';
            _detailMessage =
                'This payment session expired before confirmation. Your cart items are still saved.';
          });
          return;
        case PaymentVerificationStatus.pending:
          _verificationInFlight = false;
          if (_queuedSdkSuccess) {
            _queuedSdkSuccess = false;
            _hasQueuedSdkFailure = false;
            await _verifyGatewayOutcome(orderId: orderId);
            return;
          }
          if (_hasQueuedSdkFailure) {
            final qCode = _queuedSdkErrorCode;
            final qMsg = _queuedSdkErrorMessage;
            _hasQueuedSdkFailure = false;
            _queuedSdkErrorCode = null;
            _queuedSdkErrorMessage = null;
            await _verifyGatewayOutcome(
              orderId: orderId,
              wasErrorCallback: true,
              sdkErrorCode: qCode,
              sdkErrorMessage: qMsg,
            );
            return;
          }
          final int maxPollsForOutcome =
              verification.paymentsCount == 0 ? 3 : _maxPendingPolls;
          if (fromPendingAutoPoll &&
              verification.paymentsCount == 0 &&
              _pendingPollCount >= 3) {
            _pendingPollTimer?.cancel();
            unawaited(widget.appState.abandonPendingOnlineOrder(orderId));
            setState(() {
              _activeOrderId = null;
              _paymentSessionId = null;
              _environment = null;
              _stage = _PaymentSheetStage.cancelled;
              _statusText = 'Payment Not Completed';
              _detailMessage =
                  'No payment transaction was received by Cashfree. Tap Retry Payment to pay again — your cart items are safe.';
            });
            return;
          }
          final bool canAutoPoll = _pendingPollCount < maxPollsForOutcome;
          setState(() {
            _stage = _PaymentSheetStage.pending;
            _statusText = 'Payment Pending Verification';
            _detailMessage = verification.isTransientError
                ? 'Could not confirm payment with server yet. Checking automatically — or tap Refresh below. Do not repay until verified.'
                : canAutoPoll
                    ? 'Confirming your UPI/bank transaction automatically... Your cart is preserved safely.'
                    : 'Your UPI/bank payment is still pending confirmation. Your cart is preserved until status is confirmed.';
          });
          if (canAutoPoll) {
            _startPendingAutoPoll(orderId);
          }
          return;
      }
    } catch (e) {
      if (!mounted) return;
      _verificationInFlight = false;
      final bool canAutoPoll = _pendingPollCount < _maxPendingPolls;
      setState(() {
        _stage = _PaymentSheetStage.pending;
        _statusText = 'Payment Pending Verification';
        _detailMessage = 'Temporary connection issue while checking status. Tap Check Status to verify.';
      });
      if (canAutoPoll) {
        _startPendingAutoPoll(orderId);
      }
    }
  }

  void _confirmVerifiedOrder(String orderId) {
    if (_orderConfirmed) return;
    _orderConfirmed = true;
    _verificationInFlight = false;
    _awaitingGatewayResult = false;
    _resumeGraceTimer?.cancel();
    _pendingPollTimer?.cancel();
    widget.onConfirmed(orderId);
  }

  Future<void> _handleSafeDismiss() async {
    if (_verificationInFlight) return;
    if (_activeOrderId != null &&
        (_stage == _PaymentSheetStage.launching || _stage == _PaymentSheetStage.pending)) {
      await _verifyGatewayOutcome(
        orderId: _activeOrderId!,
        wasErrorCallback: true,
        sdkErrorMessage: 'cancelled by user',
      );
      if (!mounted || _orderConfirmed) return;
      if (_stage == _PaymentSheetStage.cancelled ||
          _stage == _PaymentSheetStage.failed ||
          _stage == _PaymentSheetStage.expired) {
        return;
      }
    }
    final discarded = await widget.onRequestDiscard();
    if (discarded && _activeOrderId != null) {
      final abandonedOrderId = _activeOrderId!;
      _activeOrderId = null;
      _paymentSessionId = null;
      _environment = null;
      unawaited(widget.appState.abandonPendingOnlineOrder(abandonedOrderId));
    }
  }

  Widget _buildStatusCard({
    required IconData icon,
    required Color accentColor,
    required Color bgColor,
    required String title,
    required String subtitle,
    required List<Widget> actions,
  }) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
              child: Icon(icon, size: 40, color: accentColor),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.textDark,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppColors.textLight,
              height: 1.45,
            ),
          ),
          if (_activeOrderId != null) ...[
            const SizedBox(height: 12),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Ref: $_activeOrderId • ₹${widget.total.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade700,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 22),
          ...actions,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleSafeDismiss();
      },
      child: Container(
        height: MediaQuery.of(context).size.height * 0.72,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(24),
          ),
        ),
        child: _stage == _PaymentSheetStage.launching || _stage == _PaymentSheetStage.verifying
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(
                      color: AppColors.primary,
                      strokeWidth: 4.5,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      _statusText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textDark,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _detailMessage.isNotEmpty
                          ? _detailMessage
                          : 'Please complete the request in your UPI app. Your cart is safe.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textLight,
                        height: 1.4,
                      ),
                    ),
                    if (_stage == _PaymentSheetStage.launching) ...[
                      const SizedBox(height: 24),
                      if (_activeOrderId != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: ElevatedButton.icon(
                            onPressed: () => _verifyGatewayOutcome(
                              orderId: _activeOrderId!,
                              fromLifecycleResume: true,
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 17),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            label: const Text('Check Payment Status'),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: _handleSafeDismiss,
                        icon: const Icon(Icons.close_rounded, size: 16, color: Colors.redAccent),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: BorderSide(color: Colors.red.shade200, width: 1.2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        ),
                        label: const Text(
                          'Cancel & Keep Cart',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                    ],
                  ],
                ),
              )
            : _stage == _PaymentSheetStage.pending
                ? _buildStatusCard(
                    icon: Icons.hourglass_top_rounded,
                    accentColor: Colors.amber.shade800,
                    bgColor: Colors.amber.shade50,
                    title: _statusText,
                    subtitle: _detailMessage,
                    actions: [
                      ElevatedButton.icon(
                        onPressed: () {
                          _pendingPollCount = 0;
                          _verifyGatewayOutcome(
                            orderId: _activeOrderId!,
                            fromLifecycleResume: true,
                          );
                        },
                        icon: const Icon(Icons.sync_rounded, size: 18),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        label: const Text('Refresh / Verify Payment Status'),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        onPressed: () => setState(() => _stage = _PaymentSheetStage.chooseMethod),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text('Retry With Another App'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _handleSafeDismiss,
                        child: const Text('Return to Checkout (Keep Cart)'),
                      ),
                    ],
                  )
                : (_stage == _PaymentSheetStage.cancelled ||
                        _stage == _PaymentSheetStage.failed ||
                        _stage == _PaymentSheetStage.expired)
                    ? _buildStatusCard(
                        icon: _stage == _PaymentSheetStage.failed
                            ? Icons.error_outline_rounded
                            : Icons.cancel_outlined,
                        accentColor: _stage == _PaymentSheetStage.failed
                            ? Colors.red.shade700
                            : Colors.orange.shade800,
                        bgColor: _stage == _PaymentSheetStage.failed
                            ? Colors.red.shade50
                            : Colors.orange.shade50,
                        title: _statusText,
                        subtitle: _detailMessage,
                        actions: [
                          ElevatedButton.icon(
                            onPressed: () => _launchPayment(_lastUpiAppPackage),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(46),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            label: const Text('Retry Payment'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: () => setState(() => _stage = _PaymentSheetStage.chooseMethod),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: const Text('Choose Different UPI App'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: _handleSafeDismiss,
                            child: const Text('Back to Checkout & Keep Cart'),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        "SECURE GATEWAY",
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 1.5,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          const Icon(Icons.lock, size: 14, color: Colors.grey),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              "CASHFREE PAYMENTS",
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w900,
                                                color: Colors.grey.shade800,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: _handleSafeDismiss,
                                  borderRadius: BorderRadius.circular(20),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: Colors.red.shade50,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: Colors.red.shade200, width: 1.2),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.close_rounded, size: 16, color: Colors.red.shade700),
                                        const SizedBox(width: 4),
                                        Text(
                                          "Cancel",
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.red.shade700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1, thickness: 1),
                          Container(
                            color: Colors.grey.shade50,
                            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  "Order Total",
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textDark,
                                  ),
                                ),
                                Text(
                                  "₹${widget.total.toStringAsFixed(0)}",
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1, thickness: 1),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: widget.paymentMethod == 'upi'
                                  ? widget.buildUpiContent(
                                      _launchPayment,
                                      widget.total,
                                      _handleSafeDismiss,
                                    )
                                  : widget.buildCardContent(
                                      () => _launchPayment(),
                                      widget.total,
                                      _handleSafeDismiss,
                                    ),
                            ),
                          ),
                        ],
                      ),
      ),
    );
  }
}
