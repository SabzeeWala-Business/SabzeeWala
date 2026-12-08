import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/colors.dart';
import '../providers/app_state.dart';
import '../models/models.dart';
import '../widgets/invoice_sheet.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:url_launcher/url_launcher.dart';

class OrderTrackingScreen extends StatefulWidget {
  final Order? order;
  const OrderTrackingScreen({super.key, this.order});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> with SingleTickerProviderStateMixin {
  late AnimationController _trackerController;
  late Animation<Offset> _scooterAnimation;
  int _minsRemaining = 12;
  Timer? _countdownTimer;
  Timer? _cancelWindowTimer;
  Timer? _refundPollTimer;
  bool _isRefreshingRefund = false;
  String _liveColony = "Sabzee Hub Colony";
  double _distanceKm = 1.6;

  void _loadLiveTrackingTelemetry() async {
    try {
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
      );
      List<Placemark> placemarks = await placemarkFromCoordinates(
        position.latitude,
        position.longitude,
      );
      if (placemarks.isNotEmpty && mounted) {
        Placemark place = placemarks.first;
        setState(() {
          _liveColony = place.subLocality ?? place.locality ?? "your location";
          _distanceKm = 1.1; 
        });
      }
    } catch (e) {
      debugPrint("Telemetry geocoding failed: $e. Using mock fallback.");
    }
  }

  @override
  void initState() {
    super.initState();
    _loadLiveTrackingTelemetry();

    // Parse initial minutes remaining from the order deliveryTime string if available
    try {
      final orderTimeStr = widget.order?.deliveryTime ?? '';
      final match = RegExp(r'(\d+)').firstMatch(orderTimeStr);
      if (match != null) {
        _minsRemaining = int.parse(match.group(1)!);
      } else {
        _minsRemaining = 14; // default matching cart screen
      }
    } catch (_) {
      _minsRemaining = 14;
    }
    
    // 20-second looping animation representing delivery guy riding along roads
    _trackerController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 15),
    )..repeat();

    _scooterAnimation = TweenSequence([
      TweenSequenceItem(
        tween: Tween<Offset>(begin: const Offset(30, 160), end: const Offset(120, 160)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<Offset>(begin: const Offset(120, 160), end: const Offset(120, 70)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween<Offset>(begin: const Offset(120, 70), end: const Offset(270, 70)),
        weight: 30,
      ),
    ]).animate(_trackerController);

    // Countdown mock timer
    _countdownTimer = Timer.periodic(const Duration(seconds: 40), (timer) {
      if (mounted && _minsRemaining > 2) {
        setState(() {
          _minsRemaining--;
        });
      }
    });

    // Live 1-second ticker for 10-minute cancellation countdown (always derived from actual order creation timestamp)
    _cancelWindowTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ord = widget.order;
      if (ord != null &&
          ord.status.toLowerCase() == 'cancelled' &&
          (ord.refundStatus == 'REFUND_PENDING' || ord.refundStatus == 'REFUND_PROCESSING' ||
              (ord.refundStatus.isEmpty && ord.paymentMethod.toUpperCase() != 'COD'))) {
        _refreshRefund(ord.id);
        int polls = 0;
        _refundPollTimer?.cancel();
        _refundPollTimer = Timer.periodic(const Duration(seconds: 8), (t) {
          if (!mounted) {
            t.cancel();
            return;
          }
          polls++;
          final appState = Provider.of<AppState>(context, listen: false);
          final latest = appState.orders.firstWhere(
            (o) => o.id == ord.id,
            orElse: () => ord,
          );
          final st = latest.refundStatus;
          if (polls >= 15 ||
              latest.status.toLowerCase() != 'cancelled' ||
              st == 'REFUND_SUCCESS' ||
              st == 'REFUND_FAILED' ||
              st == 'NONE') {
            t.cancel();
            return;
          }
          if (!_isRefreshingRefund) {
            appState.refreshOrderRefundStatus(ord.id).catchError((_) => <String, dynamic>{});
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _trackerController.dispose();
    _countdownTimer?.cancel();
    _cancelWindowTimer?.cancel();
    _refundPollTimer?.cancel();
    super.dispose();
  }

  String _formatDurationMmSs(Duration d) {
    final int totalSecs = d.inSeconds.clamp(0, 600);
    final String mins = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final String secs = (totalSecs % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _refreshRefund(String orderId) async {
    if (_isRefreshingRefund) return;
    setState(() => _isRefreshingRefund = true);
    try {
      await Provider.of<AppState>(context, listen: false).refreshOrderRefundStatus(orderId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _isRefreshingRefund = false);
    }
  }

  Future<void> _confirmAndCancelOrder(Order order, AppState appState) async {
    if (appState.isCancellingOrder(order.id)) return;
    final String pmUpper = order.paymentMethod.toUpperCase();
    final bool isOnlinePaid = pmUpper != 'COD' && order.paymentStatus.toLowerCase() == 'paid';
    final bool isOnlinePending = pmUpper != 'COD' && order.paymentStatus.toLowerCase() == 'pending';

    final String? pickedReason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.cancel_schedule_send_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Cancel This Order?',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ),
          ],
        ),
        content: Text(
          isOnlinePaid
              ? 'Order #${order.id} (₹${order.totalAmount.toStringAsFixed(0)} paid via $pmUpper) will be cancelled and your full refund will be automatically initiated back to your original $pmUpper payment source.'
              : isOnlinePending
                  ? 'Order #${order.id} will be cancelled and payment gateway status will be reconciled. If money was debited, it will be automatically refunded to your original $pmUpper source.'
                  : 'Order #${order.id} will be cancelled cleanly.',
          style: const TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textDark),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep Order'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, 'Customer cancelled within 10-minute window'),
            child: const Text('Confirm Cancellation'),
          ),
        ],
      ),
    );

    if (pickedReason == null || !mounted) return;

    try {
      final res = await appState.cancelOrderWithinWindow(
        orderId: order.id,
        reason: pickedReason,
      );
      if (!mounted) return;
      final String refStatus = (res['refundStatus'] ?? '').toString();
      final String msg = refStatus == 'REFUND_SUCCESS'
          ? 'Order cancelled. Refund confirmed to your original payment source!'
          : refStatus == 'REFUND_PROCESSING'
              ? 'Order cancelled. Original-source refund is now processing.'
              : refStatus == 'REFUND_PENDING'
                  ? 'Order cancelled. Reconciling payment status with gateway.'
                  : 'Order #${order.id} cancelled successfully.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppColors.primary),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Widget _buildRefundDetailsCard(Order order) {
    final String effectiveStatus = order.refundStatus.isNotEmpty
        ? order.refundStatus
        : (order.paymentStatus.toLowerCase() == 'refunded'
            ? 'REFUND_SUCCESS'
            : (order.paymentMethod.toUpperCase() == 'COD' &&
                    order.paymentStatus.toLowerCase() != 'paid')
                ? 'NONE'
                : order.paymentStatus.toLowerCase() == 'paid'
                    ? 'REFUND_PENDING'
                    : 'NONE');

    Color accent = Colors.orange.shade800;
    Color bg = Colors.orange.shade50;
    IconData icon = Icons.hourglass_top_rounded;
    String headline = 'Refund Pending Verification';
    String description =
        'Checking transaction status with the payment gateway before finalizing refund.';

    if (effectiveStatus == 'REFUND_SUCCESS') {
      accent = Colors.green.shade800;
      bg = Colors.green.shade50;
      icon = Icons.check_circle_rounded;
      headline = 'Refund Successful (REFUND_SUCCESS)';
      description =
          'Confirmed by gateway. Refund credited back to your original ${order.paymentMethod} payment source.';
    } else if (effectiveStatus == 'REFUND_PROCESSING') {
      accent = Colors.blue.shade800;
      bg = Colors.blue.shade50;
      icon = Icons.sync_rounded;
      headline = 'Refund Processing (REFUND_PROCESSING)';
      description =
          'Refund has been initiated to your original ${order.paymentMethod} source. Banks usually settle within 1–5 business days.';
    } else if (effectiveStatus == 'REFUND_FAILED') {
      accent = Colors.red.shade800;
      bg = Colors.red.shade50;
      icon = Icons.error_outline_rounded;
      headline = 'Refund Failed (REFUND_FAILED)';
      description =
          'The refund request could not be completed by the gateway yet. Tap Refresh or contact support.';
    } else if (effectiveStatus == 'NONE') {
      accent = Colors.grey.shade700;
      bg = Colors.grey.shade100;
      icon = Icons.info_outline_rounded;
      headline = 'No Refund Needed';
      description =
          'No online payment was captured for this cancelled order.';
    }

    final double displayAmount = order.refundAmount > 0 ? order.refundAmount : order.totalAmount;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(description, style: const TextStyle(fontSize: 12, color: AppColors.textDark, height: 1.4)),
          const Divider(height: 18),
          Text(
            'Order ID: #${order.id}\nPayment Method: ${order.paymentMethod}${effectiveStatus != 'NONE' ? '\nRefund Amount: ₹${displayAmount.toStringAsFixed(0)}' : ''}${order.refundReference.isNotEmpty ? '\nReference ID: ${order.refundReference}' : ''}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.5, color: AppColors.textDark),
          ),
          if (effectiveStatus == 'REFUND_PENDING' ||
              effectiveStatus == 'REFUND_PROCESSING' ||
              effectiveStatus == 'REFUND_FAILED') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _isRefreshingRefund ? null : () => _refreshRefund(order.id),
              icon: _isRefreshingRefund
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.refresh_rounded, size: 16, color: accent),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: accent.withValues(alpha: 0.6)),
                foregroundColor: accent,
              ),
              label: Text(_isRefreshingRefund ? 'Checking Gateway...' : 'Refresh Refund Status'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    Order? latestOrder = widget.order;
    if (widget.order != null) {
      for (final o in appState.orders) {
        if (o.id == widget.order!.id) {
          latestOrder = o;
          break;
        }
      }
    } else if (appState.orders.isNotEmpty) {
      latestOrder = appState.orders.first;
    }
    final orderId = latestOrder?.id ?? "SW9828471";
    final String statusLower = latestOrder?.status.toLowerCase() ?? 'placed';
    final bool isOngoing = latestOrder == null ||
        (statusLower != 'delivered' &&
            statusLower != 'cancelled' &&
            statusLower != 'canceled' &&
            statusLower != 'returned' &&
            statusLower != 'rejected');
    final Duration cancelRemaining =
        latestOrder != null ? Order.remainingCancellationWindow(latestOrder.date) : Duration.zero;
    final bool canCancelNow = latestOrder != null && latestOrder.isWithinCancellationWindow();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text(
          'Track Order',
          style: TextStyle(color: AppColors.textDark, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: Colors.white,
        elevation: 0.5,
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Order Status Top Banner
          Container(
            color: isOngoing
                ? const Color(0xFFF5FDF6)
                : statusLower == 'delivered'
                    ? const Color(0xFFF1F8E9)
                    : const Color(0xFFFFEBEE),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isOngoing
                        ? const Color(0xFFE8F5E9)
                        : statusLower == 'delivered'
                            ? const Color(0xFFDCEDC8)
                            : const Color(0xFFFFCDD2),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isOngoing
                        ? Icons.delivery_dining
                        : statusLower == 'delivered'
                            ? Icons.task_alt
                            : Icons.cancel_outlined,
                    color: isOngoing
                        ? AppColors.primary
                        : statusLower == 'delivered'
                            ? Colors.green.shade800
                            : Colors.red.shade800,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isOngoing
                                ? (latestOrder?.deliveryTime.startsWith('Scheduled:') ?? false
                                    ? "Scheduled Delivery"
                                    : "Arriving in")
                                : statusLower == 'delivered'
                                    ? "Order Delivered"
                                    : statusLower == 'returned'
                                        ? "Order Returned"
                                        : statusLower == 'rejected'
                                            ? "Order Rejected"
                                            : "Order Cancelled",
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textDark),
                          ),
                          const SizedBox(height: 2),
                          if (isOngoing)
                            Text(
                              (latestOrder?.deliveryTime.startsWith('Scheduled:') ?? false)
                                  ? latestOrder!.deliveryTime.replaceFirst('Scheduled: ', '')
                                  : "$_minsRemaining mins",
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppColors.primary),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Order #$orderId • ${latestOrder?.items.length ?? 0} items",
                        style: const TextStyle(fontSize: 12, color: AppColors.textLight),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1),

          // 2. LIVE VECTOR ROAD MAP CANVAS / SUMMARY BLOCK
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: isOngoing
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Map (Fixed height)
                        Container(
                          height: 240,
                          color: const Color(0xFFF9FAF9),
                          child: Stack(
                            children: [
                              // Decorative grid background
                              Positioned.fill(
                                child: Opacity(
                                  opacity: 0.04,
                                  child: GridPaper(
                                    color: Colors.green.shade900,
                                    interval: 40,
                                    subdivisions: 1,
                                  ),
                                ),
                              ),

                              // Custom Paint Road Path
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: MapPathPainter(),
                                ),
                              ),

                              // Store Marker (Storefront)
                              const Positioned(
                                left: 20,
                                top: 146,
                                child: Column(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: Colors.white,
                                      child: Icon(Icons.storefront, color: AppColors.primary, size: 18),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      "Sabzee Hub",
                                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: AppColors.textDark),
                                    ),
                                  ],
                                ),
                              ),

                              // Customer Home Marker (Pin)
                              const Positioned(
                                left: 250,
                                top: 56,
                                child: Column(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: Colors.orange,
                                      child: Icon(Icons.home, color: Colors.white, size: 18),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      "Your Home",
                                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: AppColors.textDark),
                                    ),
                                  ],
                                ),
                              ),

                              // Animated Delivery Scooter Rider
                              AnimatedBuilder(
                                animation: _scooterAnimation,
                                builder: (context, child) {
                                  final pos = _scooterAnimation.value;
                                  return Positioned(
                                    left: pos.dx,
                                    top: pos.dy - 10,
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: AppColors.primary, width: 1.5),
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppColors.primary.withOpacity(0.3),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.motorcycle,
                                        color: AppColors.primary,
                                        size: 16,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, thickness: 1),

                        // List of items in ongoing order
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                "Items in this order:",
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textDark),
                              ),
                              const SizedBox(height: 10),
                              ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: latestOrder?.items.length ?? 0,
                                itemBuilder: (context, idx) {
                                  final item = latestOrder!.items[idx];
                                  return Card(
                                    elevation: 0,
                                    margin: const EdgeInsets.only(bottom: 8),
                                    color: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(color: Colors.grey.shade100),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.product.name,
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                ),
                                                Text(
                                                  "${item.selectedUnit} x ${item.quantity}",
                                                  style: const TextStyle(fontSize: 11, color: AppColors.textLight),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Text(
                                            "₹${(item.price * item.quantity).toStringAsFixed(0)}",
                                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : Container(
                      color: const Color(0xFFF9FAF9),
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 16),
                          Center(
                            child: Icon(
                              statusLower == 'delivered'
                                  ? Icons.verified_rounded
                                  : Icons.cancel_rounded,
                              size: 80,
                              color: statusLower == 'delivered'
                                  ? Colors.green
                                  : Colors.redAccent,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Center(
                            child: Text(
                              statusLower == 'delivered'
                                  ? "Delivered Successfully!"
                                  : "This order was Cancelled",
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: statusLower == 'delivered'
                                      ? Colors.green.shade800
                                      : Colors.red.shade800),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: Text(
                              statusLower == 'delivered'
                                  ? "Your items were delivered on time."
                                  : "Original-source refund details are tracked live below.",
                              style: const TextStyle(fontSize: 12, color: AppColors.textLight),
                            ),
                          ),
                          if (statusLower == 'cancelled' && latestOrder != null) _buildRefundDetailsCard(latestOrder),
                          const SizedBox(height: 24),
                          const Text(
                            "Items in this order:",
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textDark),
                          ),
                          const SizedBox(height: 10),
                          Builder(
                            builder: (context) {
                              final items = latestOrder?.items ?? const [];
                              return ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: items.length,
                                itemBuilder: (context, idx) {
                                  final item = items[idx];
                              return Card(
                                elevation: 0,
                                margin: const EdgeInsets.only(bottom: 8),
                                color: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  side: BorderSide(color: Colors.grey.shade100),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.product.name,
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                            Text(
                                              "${item.selectedUnit} x ${item.quantity}",
                                              style: const TextStyle(fontSize: 11, color: AppColors.textLight),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        "₹${(item.price * item.quantity).toStringAsFixed(0)}",
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                      ),
                                    ],
                                  ),
                                ),
                                  );
                                },
                              );
                            },
                          ),
                        ],
                      ),
                    ),
            ),
          ),

          // 3. STEP MILESTONE TRACKER & COURIER CARD / BOTTOM BUTTON
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(24),
                topRight: Radius.circular(24),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 10,
                  offset: const Offset(0, -3),
                ),
              ],
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isOngoing) ...[
                  // Milestone status row
                  Row(
                    children: [
                      _buildMilestoneStep("Placed", true),
                      _buildMilestoneDivider(true),
                      _buildMilestoneStep("Packing", true),
                      _buildMilestoneDivider(true),
                      _buildMilestoneStep("On the Way", true),
                      _buildMilestoneDivider(false),
                      _buildMilestoneStep("Arriving", false),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Delivery Executive Card details
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          radius: 22,
                          backgroundColor: AppColors.primaryLight,
                          child: Icon(Icons.person, color: AppColors.primary, size: 24),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "Ramesh Kumar",
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.textDark),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "Rider is en route to ${appState.userCurrentLocation.isNotEmpty ? appState.userCurrentLocation.split(',').first : _liveColony} (${_distanceKm.toStringAsFixed(1)} km away)",
                                style: const TextStyle(fontSize: 11, color: AppColors.textLight, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () async {
                            final Uri callUri = Uri.parse("tel:+919876543210");
                            try {
                              await launchUrl(callUri);
                            } catch (_) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text("Calling Ramesh Kumar (+91 98765 43210)...")),
                                );
                              }
                            }
                          },
                          borderRadius: BorderRadius.circular(100),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.grey.shade200),
                            ),
                            child: const Icon(Icons.phone, color: AppColors.primary, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // 10-Minute Order Cancellation Window + Countdown
                if (isOngoing && latestOrder != null) ...[
                  if (canCancelNow)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.timer_outlined, color: Colors.amber.shade900, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Cancel within ${_formatDurationMmSs(cancelRemaining)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: Colors.amber.shade900,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Paid orders refund automatically to original payment source.',
                                  style: TextStyle(fontSize: 11, color: AppColors.textDark),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: appState.isCancellingOrder(latestOrder.id)
                                ? null
                                : () => _confirmAndCancelOrder(latestOrder!, appState),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red.shade600,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: appState.isCancellingOrder(latestOrder.id)
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                    ),
                                  )
                                : const Text(
                                    'Cancel Order',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                          ),
                        ],
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        '10-minute customer cancellation window has expired.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                      ),
                    ),
                ],

                // Tax Invoice & Back to Home Action Buttons
                if (latestOrder != null) ...[
                  OutlinedButton.icon(
                    onPressed: () => _showInvoiceSheet(context, latestOrder!, appState),
                    icon: const Icon(Icons.receipt_long_rounded, color: AppColors.primary, size: 18),
                    label: const Text(
                      "View Official Tax Invoice",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.primary),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.primary, width: 1.5),
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],

                // Back to home button
                ElevatedButton(
                  onPressed: () {
                    Provider.of<AppState>(context, listen: false).setNavIndex(0);
                    Navigator.popUntil(context, (route) => route.isFirst);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    "Back to Home",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  void _showInvoiceSheet(BuildContext context, Order order, AppState appState) {
    InvoiceSheet.show(context, order, appState);
  }

  Widget _buildMilestoneStep(String label, bool isDone) {
    return Column(
      children: [
        Icon(
          isDone ? Icons.check_circle : Icons.radio_button_off,
          color: isDone ? AppColors.primary : Colors.grey.shade300,
          size: 20,
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: isDone ? AppColors.textDark : AppColors.textLight,
          ),
        ),
      ],
    );
  }

  Widget _buildMilestoneDivider(bool isDone) {
    return Expanded(
      child: Container(
        height: 3,
        color: isDone ? AppColors.primary : Colors.grey.shade200,
        margin: const EdgeInsets.only(bottom: 14),
      ),
    );
  }
}

class MapPathPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Road background
    final roadBgPaint = Paint()
      ..color = Colors.grey.shade200
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(48, 166)
      ..lineTo(138, 166)
      ..lineTo(138, 76)
      ..lineTo(288, 76);

    canvas.drawPath(path, roadBgPaint);

    // Active progress road layer
    final roadProgressPaint = Paint()
      ..color = AppColors.primary.withOpacity(0.2)
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(path, roadProgressPaint);

    // Dashed center line
    final dashPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;

    final dashPath = Path()
      ..moveTo(48, 166)
      ..lineTo(138, 166)
      ..lineTo(138, 76)
      ..lineTo(288, 76);

    canvas.drawPath(dashPath, dashPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
