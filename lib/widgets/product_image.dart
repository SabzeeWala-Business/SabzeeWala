import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../constants/colors.dart';

class ProductImage extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;

  const ProductImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
  });

  /// Helper retained for backward compatibility with callers
  static String getLocalAssetOrUrl(String originalUrl) => originalUrl.trim();

  /// Canonical memory cache width tier so thumbnails across Home, Category,
  /// Cart, Checkout, and Order screens hit the exact same ImageCache entry.
  static int resolveMemCacheWidth(double? width) {
    if (width != null && width.isFinite && width > 180) {
      return 720;
    }
    return 360;
  }

  /// Safely warms the shared memory + disk image cache for a URL without throwing on offline errors.
  static void precacheUrl(String rawUrl, {double? width}) {
    final trimmed = rawUrl.trim();
    if (!trimmed.startsWith('http')) return;
    try {
      final ImageProvider provider = ResizeImage(
        CachedNetworkImageProvider(trimmed, cacheKey: trimmed),
        width: resolveMemCacheWidth(width),
      );
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (_, _) => stream.removeListener(listener),
        onError: (_, _) => stream.removeListener(listener),
      );
      stream.addListener(listener);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final double iconSize =
        (width != null && width!.isFinite) ? (width! * 0.45).clamp(16.0, 48.0) : 32.0;

    final int cacheW = resolveMemCacheWidth(width);
    final String trimmedUrl = imageUrl.trim();

    // 1. Empty or null image URL -> Display sleek eco fallback icon
    if (trimmedUrl.isEmpty || trimmedUrl == 'null') {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Icon(
            Icons.eco_outlined,
            size: iconSize,
            color: AppColors.primary,
          ),
        ),
      );
    }

    // 2. Local asset (e.g. assets/images/...)
    if (trimmedUrl.startsWith('assets/')) {
      return Image.asset(
        trimmedUrl,
        width: width,
        height: height,
        fit: fit,
        cacheWidth: cacheW,
        errorBuilder: (context, error, stackTrace) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Icon(
              Icons.eco_outlined,
              size: iconSize,
              color: AppColors.primary,
            ),
          ),
        ),
      );
    }

    // 3. Network URL (shared disk + decoded memory cache keyed by exact URL)
    return CachedNetworkImage(
      imageUrl: trimmedUrl,
      cacheKey: trimmedUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: cacheW,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholderFadeInDuration: Duration.zero,
      useOldImageOnUrlChange: true,
      placeholder: (context, url) => Container(
        width: width,
        height: height,
        color: Colors.grey.shade50,
        child: Center(
          child: Icon(
            Icons.eco_outlined,
            size: iconSize,
            color: Colors.grey.shade300,
          ),
        ),
      ),
      errorWidget: (context, url, error) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Icon(
            Icons.eco_outlined,
            size: iconSize,
            color: AppColors.primary,
          ),
        ),
      ),
    );
  }
}
