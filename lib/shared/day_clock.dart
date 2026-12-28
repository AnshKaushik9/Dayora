import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

final presentationClock = Provider<DateTime Function()>((ref) => DateTime.now);

DateTime displayTime(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(presentationClock)();

/// Current time for a page that shows the day. It is built again when the day
/// or the part of the day changes.
DateTime watchTime(BuildContext context) {
  context.dependOnInheritedWidgetOfExactType<_DayPart>();
  return displayTime(context);
}

String greeting(DateTime now) => switch (now.hour) {
  < 12 => 'Good morning',
  < 18 => 'Good afternoon',
  < 22 => 'Good evening',
  _ => 'Good night',
};

/// Announces midnight and the hours at which the greeting changes, both while
/// the app is open and when it returns to the front.
class DayClock extends StatefulWidget {
  const DayClock({required this.child, this.onNewDay, super.key});
  final Widget child;
  final VoidCallback? onNewDay;

  @override
  State<DayClock> createState() => _DayClockState();
}

class _DayClockState extends State<DayClock> with WidgetsBindingObserver {
  static const _hours = [12, 18, 22, 24];
  late DateTime _part = _partOf(displayTime(context));
  Timer? _timer;

  /// Start of the part of the day that [now] falls in.
  static DateTime _partOf(DateTime now) => DateTime(
    now.year,
    now.month,
    now.day,
    [0, ..._hours].lastWhere((hour) => hour <= now.hour),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    final now = displayTime(context);
    final next = DateTime(
      now.year,
      now.month,
      now.day,
      _hours.firstWhere((hour) => hour > now.hour),
    );
    _timer = Timer(next.difference(now), _check);
  }

  void _check() {
    if (!mounted) return;
    final part = _partOf(displayTime(context));
    if (part != _part) {
      final newDay = !DateUtils.isSameDay(part, _part);
      setState(() => _part = part);
      if (newDay) widget.onNewDay?.call();
    }
    _wait();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android can pause timers in the background.
    if (state == AppLifecycleState.resumed) _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _DayPart(start: _part, child: widget.child);
}

class _DayPart extends InheritedWidget {
  const _DayPart({required this.start, required super.child});
  final DateTime start;

  @override
  bool updateShouldNotify(_DayPart old) => start != old.start;
}
