import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../services/live_stream_service.dart';
import '../theme/hig_theme.dart';
import 'hig_hover.dart';

class HigAvatar extends StatelessWidget {
  final String initials;
  final String colorHex;
  final String? avatarUrl;
  final double size;
  final bool isGroup;
  final bool showOnlineDot;
  final String? liveUserId;

  const HigAvatar({
    super.key,
    required this.initials,
    required this.colorHex,
    this.avatarUrl,
    this.size = 48,
    this.isGroup = false,
    this.showOnlineDot = false,
    this.liveUserId,
  });

  Widget _buildAvatarCore(BuildContext context, {double? overrideSize}) {
    final effSize = overrideSize ?? size;
    final hasPhoto = avatarUrl != null && avatarUrl!.trim().isNotEmpty;
    final bgColor = HigTheme.parseHexColor(colorHex);
    Widget inner = hasPhoto
        ? ClipOval(
            child: Image.network(
              avatarUrl!,
              width: effSize,
              height: effSize,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => SizedBox(
                width: effSize,
                height: effSize,
                child: _buildFallback(bgColor, effSize),
              ),
            ),
          )
        : _buildFallback(bgColor, effSize);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        inner,
        if (isGroup)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: effSize * 0.36,
              height: effSize * 0.36,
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
                  size: effSize * 0.19,
                ),
              ),
            ),
          )
        else if (showOnlineDot)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: effSize * 0.28,
              height: effSize * 0.28,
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

  Widget _buildFallback(Color bgColor, double effSize) {
    return Container(
      width: effSize,
      height: effSize,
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
              size: effSize * 0.48,
            )
          : Text(
              initials,
              style: TextStyle(
                color: CupertinoColors.white,
                fontSize: effSize * 0.37,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetUserId = liveUserId;
    final liveService = LiveStreamService.activeInstance;
    if (targetUserId == null ||
        targetUserId.isEmpty ||
        isGroup ||
        liveService == null) {
      return _buildAvatarCore(context);
    }

    return ListenableBuilder(
      listenable: liveService,
      builder: (context, _) {
        final stream = liveService.activeStreamForHost(targetUserId);
        if (stream == null) {
          return _buildAvatarCore(context);
        }
        final ringPad = size >= 44 ? 2.5 : 2.0;
        final gapPad = size >= 44 ? 2.0 : 1.5;
        final innerSize = (size - (ringPad + gapPad) * 2).clamp(14.0, size);
        final showBadge = size >= 34;

        return HigPointer(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final cb = LiveStreamService.onTapLiveStream;
              if (cb != null) unawaited(cb(stream));
            },
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  width: size,
                  height: size,
                  padding: EdgeInsets.all(ringPad),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFFFF3B30),
                        Color(0xFFFF2D55),
                        Color(0xFFFF9500),
                      ],
                    ),
                  ),
                  child: Container(
                    padding: EdgeInsets.all(gapPad),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color:
                          CupertinoColors.systemBackground.resolveFrom(context),
                    ),
                    child: _buildAvatarCore(context, overrideSize: innerSize),
                  ),
                ),
                if (showBadge)
                  Positioned(
                    bottom: -4,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: size >= 64 ? 6 : 4,
                        vertical: 1.2,
                      ),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemRed,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: CupertinoColors.systemBackground
                              .resolveFrom(context),
                          width: 1.3,
                        ),
                      ),
                      child: Text(
                        'CANLI',
                        style: TextStyle(
                          color: CupertinoColors.white,
                          fontSize: size >= 64 ? 9 : 7,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
