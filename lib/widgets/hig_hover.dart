import 'package:flutter/cupertino.dart';

import '../theme/hig_theme.dart';

/// Wraps [child] with a pointing-hand mouse cursor when [enabled] is true.
class HigPointer extends StatelessWidget {
  final Widget child;
  final bool enabled;

  const HigPointer({
    super.key,
    required this.child,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: child,
    );
  }
}

/// Tracks desktop/web hover and press state and shows a pointing-hand cursor
/// whenever [onTap] or [onSecondaryTap] is provided.
class HigHoverBuilder extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final ValueChanged<Offset>? onSecondaryTapPosition;
  final HitTestBehavior behavior;
  final Widget Function(BuildContext context, bool isHovered, bool isPressed)
      builder;

  const HigHoverBuilder({
    super.key,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onSecondaryTapPosition,
    this.behavior = HitTestBehavior.opaque,
    required this.builder,
  });

  @override
  State<HigHoverBuilder> createState() => _HigHoverBuilderState();
}

class _HigHoverBuilderState extends State<HigHoverBuilder> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final clickable = widget.onTap != null ||
        widget.onLongPress != null ||
        widget.onSecondaryTap != null ||
        widget.onSecondaryTapPosition != null;
    final hasSecondary =
        widget.onSecondaryTap != null || widget.onSecondaryTapPosition != null;
    return MouseRegion(
      cursor: clickable ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered || _pressed) {
          setState(() {
            _hovered = false;
            _pressed = false;
          });
        }
      },
      child: GestureDetector(
        behavior: widget.behavior,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTapUp: hasSecondary
            ? (details) {
                widget.onSecondaryTapPosition?.call(details.globalPosition);
                widget.onSecondaryTap?.call();
              }
            : null,
        onTapDown: widget.onTap != null
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: widget.onTap != null
            ? (_) => setState(() => _pressed = false)
            : null,
        onTapCancel: widget.onTap != null
            ? () => setState(() => _pressed = false)
            : null,
        child: widget.builder(context, _hovered, _pressed),
      ),
    );
  }
}

/// An Apple-HIG-inspired interactive container with soft blue-tinted hover and
/// press states and a pointing-hand cursor.
class HigHoverSurface extends StatelessWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final ValueChanged<Offset>? onSecondaryTapPosition;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final BoxShape shape;
  final BoxBorder? border;
  final Color? baseColor;
  final Color? hoverColor;
  final Color? pressedColor;
  final bool selected;
  final Color? selectedColor;
  final AlignmentGeometry? alignment;
  final Widget child;

  const HigHoverSurface({
    super.key,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onSecondaryTapPosition,
    this.margin,
    this.padding,
    this.width,
    this.height,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
    this.border,
    this.baseColor,
    this.hoverColor,
    this.pressedColor,
    this.selected = false,
    this.selectedColor,
    this.alignment,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final defaultHoverTint = CupertinoColors.systemBlue.withValues(alpha: 0.14);
    final defaultPressTint = CupertinoColors.systemBlue.withValues(alpha: 0.22);

    Color? blendTint(Color? base, Color tint) =>
        base == null ? tint : Color.alphaBlend(tint, base);

    return HigHoverBuilder(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      onSecondaryTapPosition: onSecondaryTapPosition,
      builder: (context, hovered, pressed) {
        Color? bg = baseColor;
        if (selected) {
          bg = selectedColor ?? blendTint(baseColor, defaultHoverTint);
        } else if (pressed) {
          bg = pressedColor ?? blendTint(baseColor, defaultPressTint);
        } else if (hovered) {
          bg = hoverColor ?? blendTint(baseColor, defaultHoverTint);
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: width,
          height: height,
          margin: margin,
          padding: padding,
          alignment: alignment,
          decoration: BoxDecoration(
            color: bg,
            shape: shape,
            borderRadius: shape == BoxShape.circle ? null : borderRadius,
            border: border,
          ),
          child: child,
        );
      },
    );
  }
}

/// Drop-in replacement for [CupertinoListTile] with pointer cursor and subtle
/// HIG hover/press background feedback when [onTap] is provided.
class HigListTile extends StatefulWidget {
  final Widget? leading;
  final double leadingSize;
  final double leadingToTitle;
  final Widget title;
  final Widget? subtitle;
  final Widget? additionalInfo;
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final Color? hoverColor;

  const HigListTile({
    super.key,
    this.leading,
    this.leadingSize = 28.0,
    this.leadingToTitle = 16.0,
    required this.title,
    this.subtitle,
    this.additionalInfo,
    this.trailing,
    this.padding,
    this.onTap,
    this.backgroundColor,
    this.hoverColor,
  });

  @override
  State<HigListTile> createState() => _HigListTileState();
}

class _HigListTileState extends State<HigListTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final baseBg = widget.backgroundColor ??
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);

    if (widget.onTap == null) {
      return CupertinoListTile(
        leading: widget.leading,
        leadingSize: widget.leadingSize,
        leadingToTitle: widget.leadingToTitle,
        title: widget.title,
        subtitle: widget.subtitle,
        additionalInfo: widget.additionalInfo,
        trailing: widget.trailing,
        padding: widget.padding,
        backgroundColor: widget.backgroundColor,
      );
    }

    final hoverBg = widget.hoverColor ??
        Color.alphaBlend(
          CupertinoColors.systemBlue.withValues(alpha: 0.14),
          baseBg,
        );
    final pressedBg = Color.alphaBlend(
      CupertinoColors.systemBlue.withValues(alpha: 0.22),
      baseBg,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: CupertinoListTile(
        leading: widget.leading,
        leadingSize: widget.leadingSize,
        leadingToTitle: widget.leadingToTitle,
        title: widget.title,
        subtitle: widget.subtitle,
        additionalInfo: widget.additionalInfo,
        trailing: widget.trailing,
        padding: widget.padding,
        onTap: widget.onTap,
        backgroundColor: _hovered ? hoverBg : widget.backgroundColor,
        backgroundColorActivated: pressedBg,
      ),
    );
  }
}

/// Grouped HIG card action button (e.g. Voice / Video Call tiles in Chat Info)
/// matching the soft blue-tinted hover/press appearance and pointer cursor.
class HigActionCardButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final Color accentColor;

  const HigActionCardButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
    this.accentColor = CupertinoColors.systemBlue,
  });

  @override
  Widget build(BuildContext context) {
    final baseBg = HigTheme.groupedCardColor(context);
    final enabled = onPressed != null;
    final effectiveColor = enabled
        ? accentColor
        : CupertinoColors.tertiaryLabel.resolveFrom(context);

    return HigHoverBuilder(
      onTap: onPressed,
      builder: (context, hovered, pressed) {
        final Color bg;
        if (!enabled) {
          bg = baseBg;
        } else if (pressed) {
          bg = Color.alphaBlend(accentColor.withValues(alpha: 0.26), baseBg);
        } else if (hovered) {
          bg = Color.alphaBlend(accentColor.withValues(alpha: 0.18), baseBg);
        } else {
          bg = baseBg;
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: effectiveColor),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: effectiveColor,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
