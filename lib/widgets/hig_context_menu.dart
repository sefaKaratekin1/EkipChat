import 'package:flutter/cupertino.dart';

import 'hig_hover.dart';

class HigContextMenuAction {
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final bool isDestructive;
  final VoidCallback onPressed;

  const HigContextMenuAction({
    required this.label,
    this.icon,
    this.iconColor,
    this.isDestructive = false,
    required this.onPressed,
  });
}

/// Shows an Apple-HIG desktop context popover anchored at [position]
/// and clamped within the current viewport bounds.
Future<void> showHigCursorMenu({
  required BuildContext context,
  required Offset position,
  required List<HigContextMenuAction> actions,
  Widget Function(BuildContext menuContext)? headerBuilder,
}) async {
  const double menuWidth = 256.0;
  const double paddingEdge = 12.0;
  final media = MediaQuery.of(context);
  final screenSize = media.size;
  final estimatedMenuHeight =
      (headerBuilder != null ? 64.0 : 0.0) + actions.length * 42.0 + 16.0;

  double left = position.dx;
  if (left + menuWidth > screenSize.width - paddingEdge) {
    left = screenSize.width - menuWidth - paddingEdge;
  }
  if (left < paddingEdge) left = paddingEdge;

  double top = position.dy;
  final bottomLimit =
      screenSize.height - media.padding.bottom - paddingEdge;
  if (top + estimatedMenuHeight > bottomLimit) {
    top = position.dy - estimatedMenuHeight;
  }
  final topLimit = media.padding.top + paddingEdge;
  if (top + estimatedMenuHeight > bottomLimit) {
    top = bottomLimit - estimatedMenuHeight;
  }
  if (top < topLimit) top = topLimit;

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x14000000),
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (dialogCtx, _, __) {
      final cardBg = CupertinoColors.secondarySystemGroupedBackground
          .resolveFrom(dialogCtx)
          .withValues(alpha: 0.97);
      final sepColor = CupertinoColors.separator.resolveFrom(dialogCtx);

      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => Navigator.of(dialogCtx).pop(),
              onSecondaryTapDown: (_) => Navigator.of(dialogCtx).pop(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: menuWidth,
            child: CupertinoPopupSurface(
              isSurfacePainted: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (headerBuilder != null) ...[
                    headerBuilder(dialogCtx),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: sepColor, width: 0.5),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x2E000000),
                          blurRadius: 20,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0)
                            Container(height: 0.5, color: sepColor),
                          _CursorMenuRow(
                            action: actions[i],
                            onTrigger: () {
                              Navigator.of(dialogCtx).pop();
                              actions[i].onPressed();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          alignment: Alignment.topLeft,
          child: child,
        ),
      );
    },
  );
}

class _CursorMenuRow extends StatelessWidget {
  final HigContextMenuAction action;
  final VoidCallback onTrigger;

  const _CursorMenuRow({
    required this.action,
    required this.onTrigger,
  });

  @override
  Widget build(BuildContext context) {
    final color = action.isDestructive
        ? CupertinoColors.systemRed
        : CupertinoColors.label.resolveFrom(context);

    return HigHoverSurface(
      onTap: onTrigger,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      baseColor: const Color(0x00000000),
      child: Row(
        children: [
          Expanded(
            child: Text(
              action.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: color,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          if (action.icon != null) ...[
            const SizedBox(width: 10),
            Icon(action.icon, size: 17, color: action.iconColor ?? color),
          ],
        ],
      ),
    );
  }
}
