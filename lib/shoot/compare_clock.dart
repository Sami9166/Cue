/// Two takes locked at one mark each (design 5.6). Shared time 0 is the mark;
/// both videos move together from there. Marks are never stored.
class AlignedPair {
  const AlignedPair({required this.alignA, required this.alignB, required this.durationA, required this.durationB});
  final int alignA;
  final int alignB;
  final int durationA;
  final int durationB;

  /// Earliest shared time both videos can show (≤ 0).
  int get minT => -(alignA < alignB ? alignA : alignB);

  /// Latest shared time both videos can show (≥ 0).
  int get maxT {
    final a = durationA - alignA, b = durationB - alignB;
    return a < b ? a : b;
  }

  (int, int) positionsAt(int t) {
    final c = t.clamp(minT, maxT);
    return (alignA + c, alignB + c);
  }

  int sharedTimeOf({required int positionA}) => positionA - alignA;

  /// How far B is ahead (+) or behind (−) where it should be for A's position.
  int driftMs({required int positionA, required int positionB}) => (positionB - alignB) - (positionA - alignA);

  bool needsResync({required int positionA, required int positionB, int toleranceMs = 80}) =>
      driftMs(positionA: positionA, positionB: positionB).abs() > toleranceMs;
}

String _mss(int ms, {bool tenths = false}) {
  final m = ms ~/ 60000, s = (ms % 60000) ~/ 1000;
  final base = '$m:${s.toString().padLeft(2, '0')}';
  return tenths ? '$base.${(ms % 1000) ~/ 100}' : base;
}

/// `+0:03.2`, `-1:01.5`, `±0:00.0` around the mark.
String signedLabel(int ms) => '${ms == 0 ? '±' : ms > 0 ? '+' : '-'}${_mss(ms.abs(), tenths: true)}';

/// `1:23` for a position.
String clockLabel(int ms) => _mss(ms < 0 ? 0 : ms);
