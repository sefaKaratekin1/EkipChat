import 'package:flutter/cupertino.dart';

import '../theme/hig_theme.dart';

class HigAvatar extends StatelessWidget {
  final String initials;
  final String colorHex;
  final String? avatarUrl;
  final double size;
  final bool isGroup;
  final bool showOnlineDot;

  const HigAvatar({
    super.key,
    required this.initials,
    required this.colorHex,
    this.avatarUrl,
    this.size = 48,
    this.isGroup = false,
    this.showOnlineDot = false,
  });

  Widget _buildFallback() {
    final bgColor = HigTheme.parseHexColor(colorHex);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            bgColor,
            bgColor.withValues(alpha: 0.78),
          ],
        ),
      ),
      alignment: Alignment.center,
      child: isGroup && initials.isEmpty
          ? Icon(
              CupertinoIcons.person_3_fill,
              color: CupertinoColors.white,
              size: size * 0.48,
            )
          : Text(
              initials,
              style: TextStyle(
                color: CupertinoColors.white,
                fontSize: size * 0.37,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = avatarUrl != null && avatarUrl!.trim().isNotEmpty;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (hasPhoto)
          ClipOval(
            child: Image.network(
              avatarUrl!,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _buildFallback(),
            ),
          )
        else
          _buildFallback(),
        if (isGroup)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: size * 0.36,
              height: size * 0.36,
              decoration: BoxDecoration(
                color: CupertinoColors.systemBackground.resolveFrom(context),
                shape: BoxShape.circle,
              ),
              padding: const EdgeInsets.all(2),
              child: Container(
                decoration: const BoxDecoration(
                  color: CupertinoColors.systemBlue,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  CupertinoIcons.person_2_fill,
                  color: CupertinoColors.white,
                  size: size * 0.19,
                ),
              ),
            ),
          )
        else if (showOnlineDot)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: size * 0.28,
              height: size * 0.28,
              decoration: BoxDecoration(
                color: CupertinoColors.systemGreen,
                shape: BoxShape.circle,
                border: Border.all(
                  color: CupertinoColors.systemBackground.resolveFrom(context),
                  width: 2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
