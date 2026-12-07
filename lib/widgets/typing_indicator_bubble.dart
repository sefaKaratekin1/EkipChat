import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/hig_theme.dart';

/// Animated three-dot typing indicator shown directly above the composer bar.
class TypingIndicatorBubble extends StatefulWidget {
  final String? typingLabel;

  const TypingIndicatorBubble({
    super.key,
    this.typingLabel,
  });

  @override
  State<TypingIndicatorBubble> createState() => _TypingIndicatorBubbleState();
}

class _TypingIndicatorBubbleState extends State<TypingIndicatorBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildDot(int index, Color dotColor) {
    final phase = index * 0.22;
    final raw = (_controller.value - phase) % 1.0;
    // Active pulse during the first 60% of each cycle
    final pulse = raw < 0.6 ? math.sin((raw / 0.6) * math.pi) : 0.0;
    final dy = -3.2 * pulse;
    final opacity = 0.35 + 0.65 * pulse;

    return Transform.translate(
      offset: Offset(0, dy),
      child: Opacity(
        opacity: opacity,
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dotColor = CupertinoColors.secondaryLabel.resolveFrom(context);
    final label = widget.typingLabel?.trim();

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: HigTheme.incomingBubbleColor(context),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(5),
              bottomRight: Radius.circular(18),
            ),
          ),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (label != null && label.isNotEmpty) ...[
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.systemBlue,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  _buildDot(0, dotColor),
                  const SizedBox(width: 4),
                  _buildDot(1, dotColor),
                  const SizedBox(width: 4),
                  _buildDot(2, dotColor),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
