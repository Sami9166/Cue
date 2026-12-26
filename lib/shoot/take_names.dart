final _forbidden = RegExp(r'[\\/:*?"<>|]');

/// `대본명_씬이름_NN` (design 5.5; the scene name up to its first comma, as in
/// the prototype), with characters a file name cannot hold replaced by `_`.
String defaultTakeName(String scriptTitle, String sceneName, int takeNo) =>
    '${scriptTitle.trim()}_${sceneName.split(',').first.trim()}_${takeNo.toString().padLeft(2, '0')}'.replaceAll(_forbidden, '_');

/// `연습_12월03일_01` for free shooting; [no] counts that day's free takes.
String freeTakeName(DateTime day, int no) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '연습_${two(day.month)}월${two(day.day)}일_${two(no)}';
}

final _freeName = RegExp(r'^연습_\d{2}월\d{2}일_(\d+)$');

/// What a take is called on screen: '테이크 17' or '연습 01' while it has the
/// name the app gave it, and the name itself once the user chose one.
String takeLabel({required String fileName, required int takeNo, String? scriptTitle, String? sceneName}) {
  if (scriptTitle != null && sceneName != null && fileName == defaultTakeName(scriptTitle, sceneName, takeNo)) {
    return '테이크 ${takeNo.toString().padLeft(2, '0')}';
  }
  final free = _freeName.firstMatch(fileName);
  return free == null ? fileName : '연습 ${free.group(1)}';
}

/// Null when [name] can be saved; otherwise the message to show.
String? takeNameError(String name) {
  if (name.trim().isEmpty) return '파일 이름을 입력해 주세요.';
  if (_forbidden.hasMatch(name)) return r'파일 이름에 \ / : * ? " < > | 는 쓸 수 없어요.';
  return null;
}
