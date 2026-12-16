import 'package:flutter/cupertino.dart';

/// Pulsing Apple HIG skeleton placeholder block with light/dark adaptation.
class HigSkeletonBox extends StatefulWidget {
  final double? width;
  final double height;
  final double borderRadius;
  final BoxShape shape;

  const HigSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 10,
    this.shape = BoxShape.rectangle,
  });

  @override
  State<HigSkeletonBox> createState() => _HigSkeletonBoxState();
}

class _HigSkeletonBoxState extends State<HigSkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    )..repeat(reverse: true);
    _pulse = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = CupertinoColors.systemFill.resolveFrom(context);
    final highlightColor =
        CupertinoColors.secondarySystemFill.resolveFrom(context);

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final color = Color.lerp(baseColor, highlightColor, _pulse.value);
        return Container(
          width: widget.shape == BoxShape.circle ? widget.height : widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: color,
            shape: widget.shape,
            borderRadius: widget.shape == BoxShape.circle
                ? null
                : BorderRadius.circular(widget.borderRadius),
          ),
        );
      },
    );
  }
}

/// Sliver skeleton placeholder cards matching [_FeedPostCard] proportions.
class HigFeedSkeletonSliver extends StatelessWidget {
  final int count;

  const HigFeedSkeletonSliver({super.key, this.count = 3});

  @override
  Widget build(BuildContext context) {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => _FeedSkeletonCard(showMedia: index == 0),
        childCount: count,
      ),
    );
  }
}

class _FeedSkeletonCard extends StatelessWidget {
  final bool showMedia;

  const _FeedSkeletonCard({this.showMedia = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemGroupedBackground
            .resolveFrom(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: CupertinoColors.separator.resolveFrom(context),
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              HigSkeletonBox(height: 40, shape: BoxShape.circle),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HigSkeletonBox(width: 130, height: 14, borderRadius: 6),
                    SizedBox(height: 6),
                    HigSkeletonBox(width: 170, height: 11, borderRadius: 5),
                  ],
                ),
              ),
              HigSkeletonBox(width: 68, height: 26, borderRadius: 13),
            ],
          ),
          const SizedBox(height: 12),
          const HigSkeletonBox(width: double.infinity, height: 14, borderRadius: 6),
          const SizedBox(height: 7),
          const HigSkeletonBox(width: 240, height: 14, borderRadius: 6),
          if (showMedia) ...[
            const SizedBox(height: 12),
            const HigSkeletonBox(
              width: double.infinity,
              height: 190,
              borderRadius: 12,
            ),
          ],
          const SizedBox(height: 12),
          const Row(
            children: [
              HigSkeletonBox(width: 54, height: 26, borderRadius: 12),
              SizedBox(width: 10),
              HigSkeletonBox(width: 54, height: 26, borderRadius: 12),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sliver skeleton placeholder rows for [ChatsListScreen].
class HigChatListSkeletonSliver extends StatelessWidget {
  final int count;

  const HigChatListSkeletonSliver({super.key, this.count = 6});

  @override
  Widget build(BuildContext context) {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: CupertinoColors.separator.resolveFrom(context),
                width: 0.5,
              ),
            ),
          ),
          child: const Row(
            children: [
              HigSkeletonBox(height: 52, shape: BoxShape.circle),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        HigSkeletonBox(width: 140, height: 15, borderRadius: 6),
                        HigSkeletonBox(width: 38, height: 12, borderRadius: 5),
                      ],
                    ),
                    SizedBox(height: 8),
                    HigSkeletonBox(width: 220, height: 13, borderRadius: 5),
                  ],
                ),
              ),
            ],
          ),
        ),
        childCount: count,
      ),
    );
  }
}

/// Skeleton list for People & Close Friends sheet.
class HigPeopleSkeletonList extends StatelessWidget {
  final int count;

  const HigPeopleSkeletonList({super.key, this.count = 5});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: count,
      itemBuilder: (context, index) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            HigSkeletonBox(height: 42, shape: BoxShape.circle),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HigSkeletonBox(width: 130, height: 14, borderRadius: 6),
                  SizedBox(height: 6),
                  HigSkeletonBox(width: 85, height: 11, borderRadius: 5),
                ],
              ),
            ),
            HigSkeletonBox(height: 30, shape: BoxShape.circle),
            SizedBox(width: 8),
            HigSkeletonBox(width: 72, height: 28, borderRadius: 14),
          ],
        ),
      ),
    );
  }
}

/// Skeleton list for Post Comments modal.
class HigCommentsSkeletonList extends StatelessWidget {
  final int count;

  const HigCommentsSkeletonList({super.key, this.count = 4});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: count,
      itemBuilder: (context, index) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HigSkeletonBox(height: 34, shape: BoxShape.circle),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HigSkeletonBox(width: 110, height: 13, borderRadius: 5),
                  SizedBox(height: 7),
                  HigSkeletonBox(
                    width: double.infinity,
                    height: 12,
                    borderRadius: 5,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single-line auto-scaling label for [CupertinoSlidingSegmentedControl]
/// so long Turkish labels never wrap or clip on narrow iPhones.
class HigSegmentLabel extends StatelessWidget {
  final String text;

  const HigSegmentLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}
