import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../core/catalog.dart';
import '../theme.dart';
import '../../l10n/strings.dart';
import '../../state/session.dart';

IconData categoryIcon(String? id) => switch (id) {
      'siddur' => Icons.auto_stories_outlined,
      'torah-chumash' => Icons.menu_book_outlined,
      'talmud-bavli' => Icons.school_outlined,
      'talmud-yerushalmi' => Icons.account_balance_outlined,
      'mishnios' => Icons.format_list_numbered_rtl,
      'halachah' => Icons.gavel_outlined,
      'jewish-thought' => Icons.lightbulb_outline,
      'daily-dose-of-torah' => Icons.calendar_today_outlined,
      'rambam' => Icons.balance_outlined,
      'ebooks' => Icons.tablet_mac_outlined,
      _ => Icons.book_outlined,
    };

/// A page body constrained to a comfortable width and centred.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.slivers, this.maxWidth = 1040, this.controller});
  final List<Widget> slivers;
  final double maxWidth;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final side = width > maxWidth ? (width - maxWidth) / 2 : 0.0;
    final gutter = width < 600 ? 16.0 : 28.0;
    return CustomScrollView(
      controller: controller,
      slivers: [
        for (final s in slivers) SliverPadding(padding: EdgeInsets.symmetric(horizontal: side + gutter), sliver: s),
        // Clear of the iOS tab bar the page scrolls under (app shell); 0
        // where the bar takes its own space.
        SliverToBoxAdapter(child: SizedBox(height: 32 + MediaQuery.paddingOf(context).bottom)),
      ],
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.trailing, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                if (subtitle != null) Text(subtitle!, style: TextStyle(color: paper.muted, fontSize: 13)),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        children: [
          Icon(icon, size: 44, color: paper.muted.withValues(alpha: 0.6)),
          const SizedBox(height: 14),
          Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(message, style: TextStyle(color: paper.muted), textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

/// A rounded tile of the library's shelves.
class ShelfTile extends StatelessWidget {
  const ShelfTile({super.key, required this.category, required this.count, required this.onTap});
  final Category category;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: paper.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(categoryIcon(category.id), color: paper.accent, size: 22),
              ),
              const Spacer(),
              Text(context.t.shelfTitle(category), style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                '${context.t.books(count)} · ${context.t.shelfDescription(category)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: paper.muted, fontSize: 12.5, height: 1.3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// Why the session is not connected, in the interface's words.
String sessionProblem(BuildContext context, Session session) =>
    session.state == SessionState.offline ? context.t.unreachable(session.needsProxy) : session.error;

String timeAgo(int millis, [S s = S.en]) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(millis));
  if (d.inMinutes < 1) return s.justNow;
  if (d.inHours < 1) return s.minutesAgo(d.inMinutes);
  if (d.inDays < 1) return s.hoursAgo(d.inHours);
  if (d.inDays < 7) return s.daysAgo(d.inDays);
  final t = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${t.day}/${t.month}/${t.year}';
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontSize: 15.5, height: 1.3, fontWeight: FontWeight.w500)),
        duration: const Duration(seconds: 3),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: Eink.enabled ? const BorderSide(width: 2) : BorderSide.none),
      ),
      snackBarAnimationStyle: einkSnack,
    );
}
