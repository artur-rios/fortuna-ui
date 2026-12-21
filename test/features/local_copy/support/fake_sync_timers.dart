/// Timers a test advances by hand: nothing waits on real time.
library;

import 'package:fortuna_ui/features/local_copy/state/sync_timers.dart';

class _Scheduled {
  _Scheduled(this.due, this.callback, {this.interval});

  Duration due;
  final void Function() callback;
  final Duration? interval;
  bool cancelled = false;
}

class FakeSyncTimers implements SyncTimers {
  /// How far the test has advanced.
  Duration now = Duration.zero;

  final _scheduled = <_Scheduled>[];

  /// Every delay [after] was asked for, in order.
  final afterDelays = <Duration>[];

  /// The one-shot timers still waiting, by their delay from [now].
  List<Duration> get pendingAfters => [
    for (final s in _scheduled)
      if (!s.cancelled && s.interval == null) s.due - now,
  ];

  @override
  void Function() every(Duration interval, void Function() callback) {
    final scheduled = _Scheduled(now + interval, callback, interval: interval);
    _scheduled.add(scheduled);
    return () => scheduled.cancelled = true;
  }

  @override
  void Function() after(Duration delay, void Function() callback) {
    afterDelays.add(delay);
    final scheduled = _Scheduled(now + delay, callback);
    _scheduled.add(scheduled);
    return () => scheduled.cancelled = true;
  }

  /// Advances by [duration], firing each timer that falls due, in order.
  /// The caller pumps the event queue for what the callbacks start.
  void elapse(Duration duration) {
    final until = now + duration;
    while (true) {
      final due = [
        for (final s in _scheduled)
          if (!s.cancelled && s.due <= until) s,
      ]..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      final next = due.first;
      now = next.due;
      final interval = next.interval;
      if (interval == null) {
        next.cancelled = true;
        _scheduled.remove(next);
      } else {
        next.due += interval;
      }
      next.callback();
    }
    now = until;
  }
}
