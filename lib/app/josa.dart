/// Korean particles picked by the last syllable, so names read naturally
/// ("서윤을", "유진으로") instead of "서윤을(를)".
bool _hasFinal(String word, {bool rieulIsOpen = false}) {
  final w = word.trimRight();
  if (w.isEmpty) return false;
  final c = w.codeUnitAt(w.length - 1);
  if (c < 0xAC00 || c > 0xD7A3) return false;
  final jong = (c - 0xAC00) % 28;
  if (rieulIsOpen && jong == 8) return false; // ㄹ takes 로, not 으로
  return jong != 0;
}

String eul(String w) => '$w${_hasFinal(w) ? '을' : '를'}';
String euro(String w) => '$w${_hasFinal(w, rieulIsOpen: true) ? '으로' : '로'}';
