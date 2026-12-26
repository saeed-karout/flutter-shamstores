import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/paged_list.dart';
import '../utils/constants.dart';

void showNotice(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      backgroundColor: error ? AppColors.error : AppColors.ink,
      content: Row(children: [
        Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: error ? Colors.white : AppColors.go, size: 21),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ]),
    ));
}

class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;
  final Color? borderColor;

  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.color = AppColors.surface,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: borderColor ?? AppColors.line),
        ),
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      );
}

class Tag extends StatelessWidget {
  final String text;
  final IconData? icon;
  final Color color;
  final Color? background;

  const Tag(this.text, {super.key, this.icon, this.color = AppColors.ink, this.background});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: background ?? color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15, color: color), const SizedBox(width: 5)],
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color, height: 1.5)),
          ),
        ]),
      );
}

/// زرّ ينتظر نتيجته ولا يقبل ضغطةً ثانية أثناءها
class BusyButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onPressed;
  final bool go;
  final IconData? icon;

  const BusyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.go = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        style: go
            ? FilledButton.styleFrom(
                backgroundColor: AppColors.go,
                foregroundColor: AppColors.ink,
                disabledBackgroundColor: AppColors.go.withValues(alpha: busy ? 0.55 : 0.35))
            : null,
        child: busy
            ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.6))
            : Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
                Flexible(child: Text(label, textAlign: TextAlign.center)),
              ]),
      );
}

/// سحبٌ للتأكيد — لما لا رجعة فيه.
///
/// الهاتف على حاملٍ في مركبةٍ تهتزّ، وفي الجيب شاشته مضيئة: «تم التسليم»
/// بلمسةٍ واحدة يُضغط خطأً. والسحب يحمي بلا نافذة تأكيد إضافية.
class SlideToConfirm extends StatefulWidget {
  final String label;
  final Future<void> Function() onConfirm;
  final bool enabled;

  const SlideToConfirm({super.key, required this.label, required this.onConfirm, this.enabled = true});

  @override
  State<SlideToConfirm> createState() => _SlideToConfirmState();
}

class _SlideToConfirmState extends State<SlideToConfirm> with SingleTickerProviderStateMixin {
  static const _height = 62.0, _thumb = 54.0, _gap = 4.0;
  late final AnimationController _position =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy || !widget.enabled) return;
    setState(() => _busy = true);
    HapticFeedback.heavyImpact();
    _position.animateTo(1);
    try {
      await widget.onConfirm();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _position.animateBack(0);
      }
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // قارئ الشاشة لا يسحب: يُعرض له زرّاً عادياً
    return Semantics(
      button: true,
      enabled: widget.enabled && !_busy,
      label: widget.label,
      onTap: _confirm,
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, box) {
        final track = box.maxWidth - _thumb - _gap * 2;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // تُحسب الحركة من لمسة الإصبع: داخل ورقةٍ سفلية تنافسه على الإيماءة
          // يضيع أوّل السحب وإلا
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragUpdate: _busy || !widget.enabled
              ? null
              : (d) => _position.value += (rtl ? -d.delta.dx : d.delta.dx) / track,
          onHorizontalDragEnd: _busy || !widget.enabled
              ? null
              : (_) => _position.value > 0.82 ? _confirm() : _position.animateBack(0),
          child: AnimatedBuilder(
            animation: _position,
            builder: (context, _) => Container(
              height: _height,
              decoration: BoxDecoration(
                color: widget.enabled ? AppColors.ink : AppColors.muted,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Stack(alignment: Alignment.center, children: [
                Opacity(
                  opacity: (1 - _position.value * 1.6).clamp(0, 1),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: _thumb + 12, end: 16),
                    child: Text(widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                ),
                PositionedDirectional(
                  start: _gap + track * _position.value,
                  child: Container(
                    width: _thumb,
                    height: _thumb,
                    decoration: BoxDecoration(color: AppColors.go, borderRadius: BorderRadius.circular(16)),
                    child: _busy
                        ? const Padding(
                            padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2.8))
                        : Icon(
                            rtl
                                ? Icons.keyboard_double_arrow_left_rounded
                                : Icons.keyboard_double_arrow_right_rounded,
                            color: AppColors.ink,
                            size: 28),
                  ),
                ),
              ]),
            ),
          ),
        );
      }),
    );
  }
}

class MessageState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final String? action;
  final VoidCallback? onAction;

  const MessageState(
      {super.key, required this.icon, required this.title, this.body, this.action, this.onAction});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 40, color: AppColors.inkSoft),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          if (body != null) ...[
            const SizedBox(height: 4),
            Text(body!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onAction, child: Text(action!)),
          ],
        ]),
      );
}

/// هيكلٌ رمادي بشكل المحتوى القادم — لا دوّارة في وسط شاشةٍ فارغة
class SkeletonList extends StatefulWidget {
  final int count;
  final double height;

  const SkeletonList({super.key, this.count = 4, this.height = 92});

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _pulse.stop() : _pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'جارٍ التحميل',
        child: FadeTransition(
          opacity: Tween(begin: 0.45, end: 1.0).animate(_pulse),
          child: Column(children: [
            for (var i = 0; i < widget.count; i++)
              Container(
                height: widget.height,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(20)),
              ),
          ]),
        ),
      );
}

/// قائمةٌ مرقّمة بكل حالاتها: تحميل، وفراغ، وخطأ، وتمرير لا نهائي.
class PagedListView<T> extends StatelessWidget {
  final PagedList<T> list;
  final Widget Function(BuildContext context, T item, T? previous) itemBuilder;
  final Widget empty;
  final EdgeInsetsGeometry padding;

  const PagedListView({
    super.key,
    required this.list,
    required this.itemBuilder,
    required this.empty,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 24),
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: list,
        builder: (context, _) {
          final items = list.items;
          return RefreshIndicator(
            onRefresh: list.refresh,
            // ما قبل النهاية بشاشةٍ ونصف: الصفحة التالية تصل قبل أن يراها
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.axis == Axis.vertical &&
                    n.metrics.extentAfter < n.metrics.viewportDimension * 1.5 &&
                    list.error == null) {
                  list.loadMore();
                }
                return false;
              },
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: padding,
                itemCount: items.length + 1,
                itemBuilder: (context, i) => i < items.length
                    ? itemBuilder(context, items[i], i == 0 ? null : items[i - 1])
                    : _footer(items.isEmpty),
              ),
            ),
          );
        },
      );

  Widget _footer(bool isEmpty) {
    if (list.error != null) {
      return MessageState(
        icon: Icons.cloud_off_rounded,
        title: list.error!,
        action: 'إعادة المحاولة',
        onAction: isEmpty ? list.refresh : list.loadMore,
      );
    }
    if (isEmpty) return list.loaded ? empty : const SkeletonList();
    if (list.hasMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.6))),
      );
    }
    return const SizedBox(height: 8);
  }
}
