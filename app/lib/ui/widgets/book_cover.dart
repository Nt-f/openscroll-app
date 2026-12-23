import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/catalog.dart' show coverFile;
import '../../state/session.dart';
import '../theme.dart';

/// A volume's own cover, as the publisher pictures it, fitted whole into
/// [width] by [height]: covers differ a little in shape, and none is cropped.
///
/// The space is [width] by [height] from the first frame, whatever comes of
/// it. [fallback] stands there until the cover is here, and for good when
/// there is none: a free volume, or no connection and no copy kept.
class BookCover extends StatefulWidget {
  const BookCover({super.key, required this.sku, required this.width, required this.height, required this.fallback});
  final String sku;
  final double width, height;
  final Widget fallback;

  /// Covers seen since the app opened, so one shown again is there at once.
  /// One that failed is let go, to be asked for again another time.
  static final _seen = <String, Future<Uint8List?>>{};

  @visibleForTesting
  static void forget() => _seen.clear();

  @override
  State<BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<BookCover> {
  late Future<Uint8List?> _bytes = _load();

  @override
  void didUpdateWidget(BookCover old) {
    super.didUpdateWidget(old);
    if (old.sku != widget.sku) _bytes = _load();
  }

  Future<Uint8List?> _load() {
    final file = coverFile(widget.sku);
    if (file == null) return Future.value();
    final session = context.read<Session>();
    return BookCover._seen[file] ??= () async {
      try {
        final bytes = await session.file(file);
        return bytes.isEmpty ? null : bytes;
      } catch (_) {
        BookCover._seen.remove(file);
        return null;
      }
    }();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.width,
        height: widget.height,
        child: FutureBuilder<Uint8List?>(
          // Another volume's picture is not shown while this one's comes.
          key: ValueKey(widget.sku),
          future: _bytes,
          builder: (context, snap) {
            final fallback = Center(child: widget.fallback);
            final bytes = snap.data;
            if (bytes == null) return fallback;
            return Center(
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                // A hairline, or a white cover has no edge on a white page.
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(Corners.book), border: Border.all(color: Paper.of(context).border)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Corners.book),
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                    // Decoded near the size it is drawn, not the 700 pixels it comes at.
                    cacheHeight: (widget.height * MediaQuery.devicePixelRatioOf(context)).ceil(),
                    excludeFromSemantics: true,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => fallback,
                  ),
                ),
              ),
            );
          },
        ),
      );
}
