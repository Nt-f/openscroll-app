import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../ui/theme.dart' show sans, sansFallback;
import 'eink.dart';
import 'eink_theme.dart' show einkInk, einkPage;

/// What the e-ink device reports through the embedder (`openscroll/eink`
/// `status`): battery, Wi-Fi, frontlight. On the Kindle the stock status bar
/// and quick settings are gone while OpenScroll runs (the Kindle UI is
/// stopped), so the app shows its own. Anywhere the embedder doesn't answer,
/// [available] stays false and nothing is shown.
class EinkDevice extends ChangeNotifier {
  EinkDevice({this.channel = Eink.channel});

  static final instance = EinkDevice();

  final MethodChannel channel;

  bool available = false;
  int? battery;
  bool charging = false;
  bool wifiConnected = false;
  int light = 0;
  int lightMax = 24;

  Timer? _tick;
  DateTime now = DateTime.now();

  /// Polls once now, then on every minute boundary (the clock changes then
  /// anyway, so one partial refresh covers both).
  void start() {
    if (_tick != null) return;
    _poll();
    void schedule() {
      final t = DateTime.now();
      final next = DateTime(t.year, t.month, t.day, t.hour, t.minute + 1);
      _tick = Timer(next.difference(t), () {
        _poll();
        schedule();
      });
    }

    schedule();
  }

  Future<void> _poll() async {
    now = DateTime.now();
    try {
      final m = await channel.invokeMapMethod<String, Object?>('status');
      if (m != null) {
        available = true;
        battery = m['battery'] as int?;
        charging = m['charging'] == true;
        wifiConnected = m['wifi'] == 'CONNECTED';
        lightMax = (m['lightMax'] as int?) ?? lightMax;
        light = ((m['light'] as int?) ?? light).clamp(0, lightMax);
      }
    } on MissingPluginException {
      available = false;
    } on PlatformException {
      // Keep the last values.
    }
    notifyListeners();
  }

  /// Sets the frontlight, 0..[lightMax]. The value shows at once; the device
  /// call follows.
  /// Changes made while a call is in flight collapse into one, so dragging
  /// the slider doesn't queue a device call per step.
  Future<void> setLight(int level) async {
    light = level.clamp(0, lightMax);
    notifyListeners();
    if (_sending) return;
    _sending = true;
    try {
      int sent;
      do {
        sent = light;
        await channel.invokeMethod<void>('frontlight', {'level': sent});
      } while (sent != light);
    } on MissingPluginException {
      // Not a device with a light.
    } on PlatformException {
      // Leave the shown value; the next poll corrects it.
    } finally {
      _sending = false;
    }
  }

  bool _sending = false;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}

const _ui = TextStyle(
  fontFamily: sans,
  fontFamilyFallback: sansFallback,
  color: einkInk,
);

/// Puts the device status bar above every route on an e-ink device, and the
/// quick-settings panel it opens (light, screen refresh, exit).
class EinkStatusHost extends StatefulWidget {
  const EinkStatusHost({super.key, required this.child, this.device});

  final Widget child;

  /// For tests; the app uses [EinkDevice.instance].
  final EinkDevice? device;

  @override
  State<EinkStatusHost> createState() => _EinkStatusHostState();
}

class _EinkStatusHostState extends State<EinkStatusHost> {
  late final EinkDevice device = widget.device ?? EinkDevice.instance;
  bool open = false;

  @override
  void initState() {
    super.initState();
    if (Eink.enabled) device.start();
  }

  void _toggle() {
    setState(() => open = !open);
    // Opening and closing a panel over the page is a big change: clean it up.
    Eink.fullRefresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!Eink.enabled) return widget.child;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) {
        if (!device.available) return widget.child;
        return Column(
          children: [
            _StatusBar(device: device, open: open, onTap: _toggle),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: widget.child),
                  if (open) ...[
                    // Tapping the page under the panel closes it.
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggle,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: _QuickSettings(device: device, onClose: _toggle),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.device,
    required this.open,
    required this.onTap,
  });

  final EinkDevice device;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(device.now),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final battery = device.battery;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(
            color: einkPage,
            border: Border(bottom: BorderSide(color: einkInk, width: 1.5)),
          ),
          child: DefaultTextStyle(
            style: _ui.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
            child: Row(
              children: [
                Text(time),
                const Spacer(),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: einkInk,
                ),
                const Spacer(),
                Icon(
                  device.wifiConnected ? Icons.wifi : Icons.wifi_off,
                  size: 16,
                  color: einkInk,
                  semanticLabel: device.wifiConnected ? t.wifiOn : t.wifiOff,
                ),
                const SizedBox(width: 10),
                if (battery != null) ...[
                  Icon(
                    device.charging
                        ? Icons.battery_charging_full
                        : _batteryIcon(battery),
                    size: 16,
                    color: einkInk,
                    semanticLabel: t.battery(battery, device.charging),
                  ),
                  const SizedBox(width: 2),
                  Text('$battery%'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static IconData _batteryIcon(int percent) => switch (percent) {
    >= 90 => Icons.battery_full,
    >= 75 => Icons.battery_6_bar,
    >= 60 => Icons.battery_5_bar,
    >= 45 => Icons.battery_4_bar,
    >= 30 => Icons.battery_3_bar,
    >= 15 => Icons.battery_2_bar,
    >= 5 => Icons.battery_1_bar,
    _ => Icons.battery_0_bar,
  };
}

class _QuickSettings extends StatelessWidget {
  const _QuickSettings({required this.device, required this.onClose});

  final EinkDevice device;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final battery = device.battery;
    return Material(
      color: einkPage,
      shape: const Border(bottom: BorderSide(color: einkInk, width: 2)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: DefaultTextStyle(
          style: _ui.copyWith(fontSize: 15),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.light_mode_outlined, color: einkInk),
                  const SizedBox(width: 8),
                  Text(
                    t.frontlight,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text('${device.light} / ${device.lightMax}'),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  _StepButton(
                    icon: Icons.remove,
                    onPressed: device.light > 0
                        ? () => device.setLight(device.light - 1)
                        : null,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: _LightBar(
                        level: device.light,
                        max: device.lightMax,
                        onChanged: device.setLight,
                      ),
                    ),
                  ),
                  _StepButton(
                    icon: Icons.add,
                    onPressed: device.light < device.lightMax
                        ? () => device.setLight(device.light + 1)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    device.wifiConnected ? Icons.wifi : Icons.wifi_off,
                    size: 18,
                    color: einkInk,
                  ),
                  const SizedBox(width: 6),
                  Text(device.wifiConnected ? t.wifiOn : t.wifiOff),
                  const Spacer(),
                  if (battery != null)
                    Text(t.battery(battery, device.charging)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        onClose();
                        Eink.fullRefresh();
                      },
                      icon: const Icon(Icons.refresh),
                      label: Text(t.refreshScreen),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => SystemNavigator.pop(),
                      icon: const Icon(Icons.logout),
                      label: Text(t.exitApp),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton.outlined(
    onPressed: onPressed,
    icon: Icon(icon),
    style: IconButton.styleFrom(
      side: const BorderSide(color: einkInk, width: 2),
    ),
  );
}

/// The light level as a bar to tap or drag along: drawn, not animated, and
/// needing no overlay (the status bar sits above the app's navigator, where
/// Material's Slider can't find one for its value indicator).
class _LightBar extends StatelessWidget {
  const _LightBar({
    required this.level,
    required this.max,
    required this.onChanged,
  });

  final int level;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      void at(double dx) {
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final f = ((rtl ? width - dx : dx) / width).clamp(0.0, 1.0);
        onChanged((f * max).round());
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => at(d.localPosition.dx),
        onHorizontalDragStart: (d) => at(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => at(d.localPosition.dx),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Container(
              height: 20,
              decoration: BoxDecoration(
                border: Border.all(color: einkInk, width: 2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: max == 0 ? 0 : level / max,
                    heightFactor: 1,
                    child: const ColoredBox(color: einkInk),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
