part of 'settings_page.dart';

/// Settings → Learn: the mechanic and its dials, calibration, the review
/// deck, sync (with what it shares, in plain words), and the server.
class _LearnSection extends StatelessWidget {
  const _LearnSection();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final learn = context.watch<LearnStore>();
    final session = context.watch<Session>();
    final lt = context.lt;
    final paper = Paper.of(context);
    void set(void Function(Settings s) change) => settings.update(change);
    final (met, known) = learn.progress;
    final calibration = learn.book.calibration;
    final spaced = settings.learnMechanic == LearnMechanic.spaced;

    return _Group([
      _Row(title: lt.title, help: lt.intro),
      _Row(title: lt.progress(met, known)),
      _ChoiceRow<LearnMechanic>(
        title: lt.mechanic,
        value: settings.learnMechanic,
        options: {LearnMechanic.count: lt.mechanicCount, LearnMechanic.spaced: lt.mechanicSpaced},
        help: spaced ? lt.mechanicSpacedHelp : lt.mechanicCountHelp,
        onChanged: (v) => set((s) => s.learnMechanic = v),
      ),
      _SliderRow(
        title: lt.hideAfter(settings.learnHideAfter),
        value: settings.learnHideAfter.toDouble(),
        min: Settings.learnHideAfterRange.$1.toDouble(),
        max: Settings.learnHideAfterRange.$2.toDouble(),
        display: '${settings.learnHideAfter}',
        onChanged: (v) => set((s) => s.learnHideAfter = v.round()),
      ),
      if (!spaced)
        _SliderRow(
          title: lt.hideRate,
          value: settings.learnHideRate,
          min: 0.1,
          max: 1,
          display: '${(settings.learnHideRate * 100).round()}%',
          onChanged: (v) => set((s) => s.learnHideRate = (v * 20).round() / 20),
        ),
      _SliderRow(
        title: lt.lemmaWeight,
        value: settings.learnLemmaWeight,
        min: 0,
        max: 1,
        display: '${(settings.learnLemmaWeight * 100).round()}%',
        onChanged: (v) => set((s) => s.learnLemmaWeight = (v * 20).round() / 20),
      ),
      _Row(
        title: calibration.isEmpty ? lt.calibrate : lt.recalibrate,
        help: calibration.isEmpty ? lt.calibrateHelp : // The last band is "everything rarer", with no list to sample from.
            lt.calibratedKnown(calibration.floorBands.length, bandCount - 1),
        trailing: Icon(Icons.chevron_right, color: paper.muted),
        onTap: () => GoRouter.of(context).push('/learn/calibrate'),
      ),
      _Row(
        title: lt.review,
        help: lt.reviewHelp,
        trailing: Icon(Icons.chevron_right, color: paper.muted),
        onTap: () => GoRouter.of(context).push('/learn/review'),
      ),
      _SwitchRow(lt.onDaf, settings.learnOnDaf, (v) => set((s) => s.learnOnDaf = v), help: lt.onDafHelp),
      _SwitchRow(lt.sync, settings.learnSync, (v) => set((s) => s.learnSync = v), help: lt.syncPrivacy),
      if (settings.learnSync)
        _Row(
          title: !session.linked
              ? lt.syncNeedsAccount
              : learn.syncing
              ? lt.syncing
              : learn.syncError.isNotEmpty
              ? lt.syncFailed(learn.syncError)
              : lt.syncNow,
          trailing: session.linked && !learn.syncing ? Icon(Icons.sync, color: paper.muted) : null,
          onTap: session.linked && !learn.syncing ? () => context.read<LearnSyncDriver>().syncNow() : null,
        ),
      _Row(title: lt.analysisPrivacy),
      const _LearnServerRow(),
      _Row(
        title: lt.startOver,
        trailing: Icon(Icons.restart_alt, color: paper.muted),
        onTap: () async {
          final sure = await showDialog<bool>(
            context: context,
            animationStyle: einkNoAnimation,
            builder: (c) => AlertDialog(
              content: Text(lt.startOverConfirm),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.t.cancel)),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(lt.startOver)),
              ],
            ),
          );
          if (sure == true && context.mounted) {
            context.read<LearnStore>().resetProgress();
            context.read<LearnSyncDriver>().syncNow();
          }
        },
      ),
    ]);
  }
}

class _LearnServerRow extends StatefulWidget {
  const _LearnServerRow();

  @override
  State<_LearnServerRow> createState() => _LearnServerRowState();
}

class _LearnServerRowState extends State<_LearnServerRow> {
  late final _controller = TextEditingController(text: context.read<Settings>().learnServer);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final settings = context.read<Settings>();
    final value = Settings.normaliseProxy(_controller.text);
    settings.update((s) => s.learnServer = value);
    _controller.text = value;
    context.read<LearnAnalyses>().retry();
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return _Row(
      title: lt.server,
      help: Transport.isWeb ? lt.serverHelpWeb : lt.serverHelpNative,
      below: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                isDense: true,
                hintText: Transport.isWeb ? '' : (Settings.defaultLearnServer.isEmpty ? 'https://reader.example.com' : Settings.defaultLearnServer),
              ),
            ),
          ),
          TextButton(onPressed: _save, child: Text(context.t.save)),
        ],
      ),
    );
  }
}
