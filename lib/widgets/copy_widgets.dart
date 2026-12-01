import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';

import '../api/copy_models.dart';
import '../theme/copy_theme.dart';

/// 通用封面图：圆角 + 灰底占位 + 失败图标，避免每个页面各写一份。
class CopyCover extends StatelessWidget {
  const CopyCover({
    super.key,
    required this.url,
    this.radius = CopyStyle.cardRadius,
    this.fit = BoxFit.cover,
  });

  final String url;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final bg = CopyStyle.placeholderBg(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        fadeInDuration: const Duration(milliseconds: 220),
        fadeOutDuration: const Duration(milliseconds: 120),
        placeholder: (_, _) => ColoredBox(color: bg),
        fadeInCurve: Curves.easeOut,
        errorWidget: (_, _, _) => ColoredBox(
          color: bg,
          child: Icon(
            Icons.broken_image_outlined,
            size: 22,
            color: CopyStyle.subColor(context),
          ),
        ),
      ),
    );
  }
}

/// 热度值格式化：官方用「12.0万」「36.1w」这类写法。
String copyFormatPopular(int n) {
  if (n <= 0) return '-';
  if (n >= 10000) {
    final v = n / 10000;
    return '${v.toStringAsFixed(1)}万';
  }
  return '$n';
}

/// 把接口里的时间戳变成「YYYY-MM-DD」：
/// 详情接口给的是 `2026-11-30` 这种日期字符串，章节给的是秒级 epoch，两种都兼容。
String copyFormatDate(String? raw) {
  final v = (raw ?? '').trim();
  if (v.isEmpty) return '';
  if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(v)) return v.substring(0, 10);
  final epoch = int.tryParse(v);
  if (epoch == null || epoch <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

/// 首页/列表通用漫画卡片（封面 + 标题 + 作者 + 热度）。
class CopyComicTile extends StatelessWidget {
  const CopyComicTile({
    super.key,
    required this.comic,
    required this.onTap,
    this.showAuthor = true,
  });

  final Comic comic;
  final VoidCallback onTap;
  final bool showAuthor;

  @override
  Widget build(BuildContext context) {
    final author = comic.authors.isNotEmpty ? comic.authors.first.name : '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: CopyStyle.coverAspect,
              child: CopyCover(url: comic.cover),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            comic.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: CopyStyle.titleColor(context),
            ),
          ),
          if (showAuthor && author.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: CopyStyle.subColor(context)),
            ),
          ],
          const SizedBox(height: 3),
          Row(
            children: [
              const Icon(
                Icons.local_fire_department,
                size: 12,
                color: CopyStyle.fire,
              ),
              const SizedBox(width: 2),
              Flexible(
                child: Text(
                  copyFormatPopular(comic.popular),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: CopyStyle.fire,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 分区标题：左侧竖条 + 标题 + 右侧「更多 ›」。
class CopySectionHeader extends StatelessWidget {
  const CopySectionHeader({
    super.key,
    required this.title,
    this.onMore,
    this.moreText = '更多',
    this.trailing,
  });

  final String title;
  final VoidCallback? onMore;
  final String moreText;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        12,
        CopyStyle.hPad,
        8,
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 15,
            margin: const EdgeInsets.only(right: 6),
            decoration: BoxDecoration(
              color: CopyStyle.brand,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: CopyStyle.titleColor(context),
            ),
          ),
          const Spacer(),
          ?trailing,
          if (onMore != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMore,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text(
                      moreText,
                      style: TextStyle(
                        fontSize: 12,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: CopyStyle.subColor(context),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 官方首页那两颗描边按钮（更多 / 换一批）。
class CopyOutlineButton extends StatelessWidget {
  const CopyOutlineButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: CopyStyle.sectionBg(context),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: CopyStyle.brand.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: CopyStyle.brand),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: CopyStyle.brandDeep,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空数据占位。
class CopyEmptyHint extends StatelessWidget {
  const CopyEmptyHint({super.key, this.text = '这里还没有内容'});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 40,
              color: CopyStyle.subColor(context),
            ),
            const SizedBox(height: 8),
            Text(
              text,
              style: TextStyle(fontSize: 13, color: CopyStyle.subColor(context)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 加载失败提示。
class CopyErrorHint extends StatelessWidget {
  const CopyErrorHint({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 44,
              color: CopyStyle.subColor(context),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: CopyStyle.subColor(context),
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: CopyStyle.brand,
                side: const BorderSide(color: CopyStyle.brand),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 骨架占位方块（加载中）。
class CopyShimmerBox extends StatelessWidget {
  const CopyShimmerBox({super.key, this.height, this.width});

  final double? height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: CopyStyle.placeholderBg(context),
        borderRadius: BorderRadius.circular(CopyStyle.cardRadius),
      ),
    );
  }
}
