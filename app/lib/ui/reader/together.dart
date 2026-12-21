import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../eink/progress.dart';
import '../../core/together.dart';
import '../../core/together_signalling.dart' show TogetherFailure;
import '../../l10n/strings.dart';
import '../../state/library.dart';
import '../../state/reader.dart';
import '../../state/settings.dart';
import '../../state/together.dart';
import '../theme.dart';
import '../widgets/common.dart' show toast;
import '../widgets/popover.dart';
import 'page_views.dart' show DafSteps;

/// Learn together in the reader: the button and presence chip in the top
/// bar, the sheet that pairs, the banner that offers a partner's move, and
/// the scope that keeps the session told where this reader is.

/// Where [reader] is now, as the partner is told it. On a traditional page
/// the phrase is the translation's id the tapped words pair with, so a
/// partner reading the text sees the same phrase lit.
TogetherPosition? readerPosition(ReaderController reader, DafSteps daf) {
  final file = reader.currentFile;
  if (!reader.ready || file.isEmpty) return null;
  final onDaf = reader.sections[reader.currentSection]?.kind == SectionKind.daf;
  final phrase = onDaf
      ? (daf.file == file && daf.phrase != null ? daf.pages[file]?.rid?.call(daf.phrase!) : null)
      : (reader.selectedSection == reader.currentSection ? reader.selectedPhrase : null);
  return TogetherPosition(
    sku: reader.currentSku,
    file: file,
    // The traditional page is one row with no paragraphs: the anchor kept
    // from the text would be stale.
    at: onDaf ? '' : reader.currentAnchor,
    cat: reader.category?.id ?? '',
    phrase: phrase,
    mode: reader.mode.name,
    label: reader.placeLabel,
  );
}

Color _pastel(int c) => Color(c);

// ── The scope ───────────────────────────────────────────────────────────────

/// Keeps the session told where this reader is, and moves the reader when
/// the partner is followed.
///
/// Only moves the reader made are sent: once a scroll, tap, wheel or key
/// press has come from this reader. The landing after a move made for the
/// partner is reported with [TogetherSession.landed] instead, so two readers
/// who both follow do not chase each other's echo.
class TogetherReaderScope extends StatefulWidget {
  const TogetherReaderScope({super.key, required this.reader, required this.daf, required this.child});
  final ReaderController reader;
  final DafSteps daf;
  final Widget child;

  @override
  State<TogetherReaderScope> createState() => _TogetherReaderScopeState();
}

class _TogetherReaderScopeState extends State<TogetherReaderScope> {
  late final TogetherSession? _session = context.read<TogetherSession?>();
  StreamSubscription<TogetherMove>? _moves;

  /// Whether what the reader shows now is the reader's own doing.
  bool _ownMove = true;

  @override
  void initState() {
    super.initState();
    // Opened for the partner (a follow into another volume)? Its landing is
    // theirs, not news.
    final session = _session;
    if (session == null) return;
    final expected = session.expectedLanding;
    if (expected != null && expected.sku == widget.reader.sku) {
      _ownMove = false;
      session.expectedLanding = null;
    }
    _moves = session.moves.listen(_move);
    widget.reader.addListener(_changed);
    widget.daf.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    unawaited(_moves?.cancel());
    widget.reader.removeListener(_changed);
    widget.daf.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _active() {
    _ownMove = true;
    _session?.noteActivity();
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent) _active();
    return false;
  }

  void _changed() {
    final reader = widget.reader;
    if (reader.landing) return;
    final here = readerPosition(reader, widget.daf);
    if (here == null) return;
    _ownMove ? _session?.publish(here) : _session?.landed(here);
  }

  void _move(TogetherMove m) {
    final session = _session;
    if (!mounted || session == null) return;
    final p = m.position;
    final reader = widget.reader;
    _ownMove = false;
    if (reader.files.contains(p.file)) {
      unawaited(reader.goTo(p.file, ids: p.at.isEmpty ? const [] : [p.at]));
      session.landed(p);
      return;
    }
    // Another volume (or a book this reader is not in): through the router,
    // in place of this page, so following does not pile up readers. A
    // volume not on this account opens to the reader's usual "not in your
    // library" page.
    session.expectedLanding = p;
    session.landed(p);
    context.pushReplacement(Place(sku: p.sku, file: p.file, anchor: p.at, cat: p.cat).route);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _active(),
      onPointerSignal: (_) => _active(),
      child: widget.child,
    );
  }
}

// ── Top bar ─────────────────────────────────────────────────────────────────

/// The top bar's chip while a session is on (idle, the bar and its menu
/// offer "Learn together" like any other action): the group icon with a dot
/// for the connection's state, and the partner's name, or the code while
/// waiting for them.
class TogetherTopBarItem extends StatelessWidget {
  const TogetherTopBarItem({super.key, required this.here, required this.compact});
  final TogetherPosition? Function() here;
  final bool compact;

  /// Green connected, amber on the way, grey ended.
  static Color stateColor(TogetherSession session) => session.connected
      ? const Color(0xFF2E9E5B)
      : session.stage == TogetherStage.ended
      ? const Color(0xFF9E9E9E)
      : const Color(0xFFE0A030);

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TogetherSession?>();
    final t = context.t;
    if (session == null || (!session.active && session.stage != TogetherStage.ended)) return const SizedBox.shrink();
    final paper = Paper.of(context);
    final connected = session.connected;
    final name = session.partnerName.isNotEmpty ? session.partnerName : t.togetherPartner;
    final label = connected ? name : (session.stage == TogetherStage.ended ? t.togetherTitle : (session.code ?? t.togetherConnecting));
    final dot = stateColor(session);
    return Builder(
      builder: (b) => Tooltip(
        message: connected ? '${t.togetherWith(name)} · ${session.relayed ? t.togetherRelayed : t.togetherDirect}' : t.togetherTitle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => showTogetherSheet(b, here: here, anchor: rectOf(b)),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: connected ? _pastel(session.partnerColor).withValues(alpha: 0.18) : null,
                border: Border.all(color: connected ? _pastel(session.partnerColor) : paper.border, width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(Icons.groups_outlined, size: 22, color: paper.fg),
                      PositionedDirectional(
                        end: -2,
                        bottom: -1,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: dot, shape: BoxShape.circle, border: Border.all(color: paper.bg, width: 1.5)),
                        ),
                      ),
                    ],
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                    ),
                  ],
                  if (connected && session.relayed) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.cloud_outlined, size: 14, color: paper.muted),
                  ],
                  if (connected && session.following) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.directions_walk, size: 14, color: paper.muted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showTogetherSheet(BuildContext context, {required TogetherPosition? Function() here, Rect? anchor}) =>
    showPopover<void>(context: context, anchor: anchor, width: 400, builder: (_) => TogetherSheet(here: here));

// ── The banner ──────────────────────────────────────────────────────────────

/// The partner moved while this reader was mid-reading (or asked to be
/// joined): an offer to go, never a yank.
class TogetherBanner extends StatelessWidget {
  const TogetherBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TogetherSession?>();
    if (session == null) return const SizedBox.shrink();
    final prompt = session.prompt;
    final t = context.t;
    final paper = Paper.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      child: prompt == null
          ? const SizedBox(width: double.infinity)
          : Material(
              color: _pastel(session.partnerColor).withValues(alpha: 0.22),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                child: Row(
                  children: [
                    Icon(prompt.bring ? Icons.waving_hand_outlined : Icons.directions_walk, size: 18, color: paper.fg),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        () {
                          final name = session.partnerName.isNotEmpty ? session.partnerName : t.togetherPartner;
                          final place = prompt.position.label.isNotEmpty ? prompt.position.label : prompt.position.file;
                          return prompt.bring ? t.togetherAsks(name, place) : t.togetherMoved(name, place);
                        }(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(onPressed: session.dismissPrompt, child: Text(t.togetherNotNow)),
                    FilledButton.tonal(onPressed: session.acceptPrompt, child: Text(t.togetherGo)),
                  ],
                ),
              ),
            ),
    );
  }
}

// ── The sheet ───────────────────────────────────────────────────────────────

class TogetherSheet extends StatefulWidget {
  const TogetherSheet({super.key, required this.here});

  /// Where the reader is, for "bring partner here".
  final TogetherPosition? Function() here;

  @override
  State<TogetherSheet> createState() => _TogetherSheetState();
}

class _TogetherSheetState extends State<TogetherSheet> {
  late final Settings _settings = context.read<Settings>();
  late final TogetherSession _session;

  @override
  void initState() {
    super.initState();
    _session = context.read<TogetherSession>();
  }
  late final _name = TextEditingController(text: _settings.togetherName);
  late final _server = TextEditingController(text: _settings.togetherServer);
  final _code = TextEditingController();

  @override
  void dispose() {
    // A session that ended or failed has been seen: back to idle, and the
    // chip goes.
    if (_session.stage == TogetherStage.ended || _session.stage == TogetherStage.failed) unawaited(_session.leave());
    _name.dispose();
    _server.dispose();
    _code.dispose();
    super.dispose();
  }

  void _saveIdentity() {
    final name = _name.text.trim();
    // "reader.example.com" means https://reader.example.com.
    final server = Settings.normaliseProxy(_server.text);
    if (name != _settings.togetherName || server != _settings.togetherServer) {
      _settings.update((s) {
        s.togetherName = name.length > 40 ? name.substring(0, 40) : name;
        s.togetherServer = server;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TogetherSession>();
    final t = context.t;
    final paper = Paper.of(context);
    final theme = Theme.of(context);

    final Widget body = switch (session.stage) {
      TogetherStage.idle || TogetherStage.failed || TogetherStage.ended => _start(session, paper),
      TogetherStage.creating || TogetherStage.joining || TogetherStage.connecting => _busy(session, paper),
      TogetherStage.waiting => _waiting(session, paper),
      TogetherStage.connected => _connected(session, paper),
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.groups_outlined, color: paper.accent),
              const SizedBox(width: 10),
              Expanded(child: Text(t.togetherTitle, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 12),
          body,
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 15, color: paper.muted),
              const SizedBox(width: 8),
              Expanded(child: Text(t.togetherPrivacy, style: TextStyle(color: paper.muted, fontSize: 12.5, height: 1.35))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _start(TogetherSession session, Paper paper) {
    final t = context.t;
    final needsServer = session.site == null || _settings.togetherServer.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.stage == TogetherStage.ended) _note(t.togetherEnded, paper.muted),
        if (session.stage == TogetherStage.failed && session.failure != null) _note(t.togetherFailure(session.failure!), Theme.of(context).colorScheme.error),
        Text(t.togetherIntro, style: TextStyle(color: paper.muted, height: 1.35)),
        const SizedBox(height: 14),
        TextField(
          controller: _name,
          maxLength: 40,
          decoration: InputDecoration(labelText: t.togetherYourName, counterText: ''),
          onChanged: (_) => _saveIdentity(),
        ),
        const SizedBox(height: 10),
        Text(t.togetherYourColour, style: TextStyle(color: paper.muted, fontSize: 12.5)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final c in togetherColors)
              InkResponse(
                onTap: () => _settings.update((s) => s.togetherColor = c),
                radius: 18,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(color: session.myColor == c ? paper.fg : Colors.transparent, width: 2),
                  ),
                ),
              ),
          ],
        ),
        if (needsServer || session.failure == TogetherFailure.unavailable) ...[
          const SizedBox(height: 14),
          Text(t.togetherServerHelp, style: TextStyle(color: paper.muted, fontSize: 12.5, height: 1.35)),
          TextField(
            controller: _server,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: t.togetherServer, hintText: 'https://reader.example.com'),
            onChanged: (_) => _saveIdentity(),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: () {
            _saveIdentity();
            unawaited(session.host());
          },
          icon: const Icon(Icons.add),
          label: Text(t.togetherHost),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(letterSpacing: 3, fontWeight: FontWeight.w600),
                decoration: InputDecoration(labelText: t.togetherCodeLabel, hintText: 'AB3-K7X'),
                onSubmitted: (v) => _join(session),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(onPressed: () => _join(session), child: Text(t.togetherJoin)),
          ],
        ),
      ],
    );
  }

  void _join(TogetherSession session) {
    if (_code.text.trim().isEmpty) return;
    _saveIdentity();
    unawaited(session.join(_code.text));
  }

  Widget _note(String text, Color color) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w500)),
      );

  Widget _busy(TogetherSession session, Paper paper) {
    final t = context.t;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        const Busy(),
        const SizedBox(height: 14),
        Text(t.togetherConnecting, style: TextStyle(color: paper.muted)),
        const SizedBox(height: 8),
        TextButton(onPressed: session.leave, child: Text(t.cancel)),
      ],
    );
  }

  Widget _waiting(TogetherSession session, Paper paper) {
    final t = context.t;
    final code = session.code ?? '';
    // Read aloud in two halves: "AB3 – K7X".
    final shown = code.length == 6 ? '${code.substring(0, 3)}-${code.substring(3)}' : code;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.togetherWaiting, style: TextStyle(color: paper.muted)),
        const SizedBox(height: 12),
        SelectableText(
          shown,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w700, letterSpacing: 6, fontFeatures: [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Builder(
              builder: (b) => FilledButton.tonalIcon(
                onPressed: () => SharePlus.instance.share(ShareParams(text: t.togetherShareText(shown), sharePositionOrigin: rectOf(b))),
                icon: const Icon(Icons.ios_share),
                label: Text(t.togetherShareCode),
              ),
            ),
            const SizedBox(width: 10),
            TextButton(onPressed: session.leave, child: Text(t.cancel)),
          ],
        ),
      ],
    );
  }

  Widget _connected(TogetherSession session, Paper paper) {
    final t = context.t;
    final name = session.partnerName.isNotEmpty ? session.partnerName : t.togetherPartner;
    final here = widget.here();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(backgroundColor: _pastel(session.partnerColor), child: Text(name.characters.first, style: const TextStyle(color: Colors.black87))),
          title: Text(t.togetherWith(name)),
          subtitle: Text(
            [
              if (session.partner?.label.isNotEmpty ?? false) session.partner!.label,
              session.relayed ? t.togetherRelayed : t.togetherDirect,
            ].join(' · '),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: session.following,
          onChanged: session.setFollowing,
          title: Text(t.togetherFollow),
          subtitle: Text(t.togetherFollowHelp),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (session.partner != null)
              OutlinedButton.icon(
                onPressed: () {
                  session.goToPartner();
                  Navigator.of(context).maybePop();
                },
                icon: const Icon(Icons.directions_walk),
                label: Text(t.togetherGoToPartner),
              ),
            if (here != null)
              OutlinedButton.icon(
                onPressed: () {
                  session.bring(here);
                  toast(context, t.togetherBrought);
                  Navigator.of(context).maybePop();
                },
                icon: const Icon(Icons.waving_hand_outlined),
                label: Text(t.togetherBring),
              ),
            TextButton.icon(
              onPressed: () {
                unawaited(session.leave());
                Navigator.of(context).maybePop();
              },
              icon: const Icon(Icons.logout),
              label: Text(t.togetherLeave),
            ),
          ],
        ),
      ],
    );
  }
}
