import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/catalog.dart';
import '../state/downloads.dart';
import '../state/library.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'learning.dart';
import 'native_chrome.dart';
import 'theme.dart';
import 'widgets/bookshelf.dart';
import 'widgets/common.dart';
import 'widgets/download_all.dart';
import '../l10n/strings.dart';

class CategoryPage extends StatefulWidget {
  const CategoryPage({super.key, required this.categoryId});
  final String categoryId;

  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    context.watch<Downloads>();
    final category = categoryById(widget.categoryId);
    final paper = Paper.of(context);
    if (category == null) {
      return Scaffold(appBar: AppBar(), body: EmptyState(icon: Icons.help_outline, title: context.t.noSuchShelf, message: ''));
    }
    final langs = session.catalog.languagesIn(category.id);
    final settings = context.watch<Settings>();
    final lang = settings.langFor(category.id, langs, session.catalog.ownedLangs(category.id, context.watch<LibraryState>().access));
    final books = session.catalog.inCategory(category.id, langs.length > 1 ? lang : null);
    final readings = session.learning.readingsFor(category);

    return Scaffold(
      appBar: AppBar(
        leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/library')),
        title: Row(
          children: [
            Flexible(child: Text(context.t.shelfTitle(category), overflow: TextOverflow.ellipsis)),
            if (shelfHebrew[category.id] != null && !context.t.rtl) ...[
              const SizedBox(width: 10),
              Text(shelfHebrew[category.id]!, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 18, color: paper.muted, fontWeight: FontWeight.w500)),
            ],
          ],
        ),
      ),
      body: PageBody(
        slivers: [
          SliverToBoxAdapter(
            child: Text(context.t.shelfDescription(category), style: TextStyle(color: paper.muted)),
          ),
          if (readings.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: readings.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, i) => ActionChip(
                      avatar: Icon(Icons.today, size: 16, color: paper.accent),
                      label: Text('${context.t.program(readings[i].calendar, readings[i].label)}: ${displayReference(context, readings[i].reference)}'),
                      onPressed: () => openReading(context, category, readings[i]),
                    ),
                  ),
                ),
              ),
            ),
          if (langs.length > 1)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: SegmentedButton<String>(
                  segments: [
                    for (final l in langs) ButtonSegment(value: l, label: Text(context.t.language(l))),
                  ],
                  selected: {lang!},
                  onSelectionChanged: (s) => settings.update((x) => x.shelfLang[category.id] = s.first),
                  showSelectedIcon: false,
                ),
              ),
            ),
          SliverToBoxAdapter(child: SectionHeading(context.t.books(books.length), trailing: DownloadAllButton(title: context.t.shelfTitle(category), books: books))),
          SliverToBoxAdapter(child: Bookcase(books: books, spineHeight: MediaQuery.sizeOf(context).width < 600 ? 150 : 176)),
        ],
      ),
    );
  }
}
