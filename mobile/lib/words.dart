/// The app's few sentences that are made from numbers.
library;

const _numbers = [
  'No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', //
];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

/// Words up to twelve, digits above.
String number(int n) => n < _numbers.length ? _numbers[n] : '$n';

String weekday(DateTime d) => _days[d.weekday - 1];
String dayAndMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';

String fullDate(DateTime d) => '${dayAndMonth(d)} ${d.year}';

/// For sources that name only the month.
String monthAndYear(DateTime d) => '${_months[d.month - 1]} ${d.year}';

String countLine(int all, int far) {
  if (all == 0) return 'Nothing came overnight.';
  return '${number(all)} came overnight.${far > 0 ? ' ${number(far)} from far away.' : ''}';
}

/// In the panel for questions.
const ask = 'Ask';
const notFromArticle = 'Not from the article', articleSilent = 'The article does not say.';
const notSent = 'Not sent.', sendIt = 'Send';
const stoppedEarly = 'The answer stopped early.', askAgain = 'Ask again';

/// The third place, and a lesson.
const learnTitle = 'Learn', learnLine = 'Any topic, from what you know already.', learnHint = 'How do tides work?', learnStart = 'Start';
const lessonWord = 'Lesson', fromArticle = 'From an article', lessonFromArticle = 'A lesson from this article', learnThis = 'Learn this';
const beingWritten = 'Being written', questionWaits = 'A question waits', brokeOff = 'Broke off', notSentYet = 'Not sent';
const noConnection = 'No connection just now.', noConnectionTry = 'No connection just now. Try again.', tryAgain = 'Try again';
const wentOnElsewhere = 'This lesson went on elsewhere; here it is.', brokeOffHere = 'It broke off here.', goOn = 'Go on';
const writeToTeacher = 'Write to the teacher', thinking = 'Thinking', drawingTheMap = 'Drawing the map', lookedUp = 'Looked up';
const quizWord = 'Quiz', questionWord = 'Question', pickAll = 'Pick all that fit.', aNote = 'A note, if you like', yourAnswer = 'Your answer';
const answerIt = 'Answer', dontKnow = 'I don\u2019t know', rightWord = 'Right', notRight = 'Not right', nowYouKnow = 'Now you know';

String flowerLine(int n) => '${number(n)} ${n == 1 ? 'flower' : 'flowers'}';

/// When a morning is late, a promised time that has already passed is left out.
String notReadyLine(DateTime? readyAt, DateTime now) {
  const line = "Today's is not here yet.";
  if (readyAt == null || !readyAt.isAfter(now)) return line;
  final t = readyAt.toLocal();
  return '$line It should be by ${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}.';
}

/// What of a piece's own sentence to show under its title: all of it when it
/// [fits], else as far as the furthest of its [cuts] that does, else nothing.
/// Never a word of ours in it.
String? fitted(String? line, List<int> cuts, bool Function(String) fits) {
  if (line == null || line.trim().isEmpty) return null;
  if (fits(line)) return line;
  final all = line.runes.toList();
  for (final c in cuts.toSet().toList()..sort((a, b) => b - a)) {
    if (c < 1 || c >= all.length) continue;
    final cut = '${String.fromCharCodes(all.take(c)).replaceFirst(RegExp(r'[\s,;:]+$'), '')}\u2026';
    if (fits(cut)) return cut;
  }
  return null;
}

String authorLine(List<String> names) =>
    names.take(6).join(', ') + (names.length > 6 ? ' and ${names.length - 6} more' : '');
const saveAsMarkdown = 'Save as Markdown', notSaved = 'Not saved. Try again';
