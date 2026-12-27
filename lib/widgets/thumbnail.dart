import 'package:flutter/material.dart';

import '../utils/constants.dart';

/// صورة محلٍّ أو صنف، وتحتها أيقونة: تظهر حين لا صورة أو لم تصل من الشبكة.
class Thumbnail extends StatelessWidget {
  final String? url;
  final IconData icon;
  final double size;
  final Color background;
  final Color foreground;

  const Thumbnail({
    super.key,
    this.url,
    required this.icon,
    this.size = 48,
    this.background = AppColors.paper,
    this.foreground = AppColors.muted,
  });

  @override
  Widget build(BuildContext context) {
    final fallback = Center(child: Icon(icon, size: size * 0.5, color: foreground));
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(size * 0.3)),
        child: url == null
            ? fallback
            : Image.network(
                url!,
                fit: BoxFit.cover,
                // بحجم ظهورها: صورةٌ كاملة لكل صنف تملأ ذاكرة هاتفٍ متواضع
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (_, __, ___) => fallback,
                frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fallback,
              ),
      ),
    );
  }
}
