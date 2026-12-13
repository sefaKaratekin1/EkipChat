import 'package:flutter/cupertino.dart';

class MemberTagBadge extends StatelessWidget {
  final String tag;
  final double fontSize;

  const MemberTagBadge({
    super.key,
    required this.tag,
    this.fontSize = 12,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: CupertinoColors.systemBlue.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        tag,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: CupertinoColors.systemBlue,
        ),
      ),
    );
  }
}

class ModBadge extends StatelessWidget {
  final double fontSize;

  const ModBadge({
    super.key,
    this.fontSize = 11,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: CupertinoColors.systemPurple.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        'MOD',
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
          color: CupertinoColors.systemPurple,
        ),
      ),
    );
  }
}
