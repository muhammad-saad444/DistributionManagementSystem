// Stands in for Claude when it can't be reached: picks the report by the words in the question, in
// English or Roman Urdu. Anything it isn't sure of gets null, never an answer to another question.
import 'package:an_agency/features/ask_ai/data/ask_data.dart';

final _stopped = RegExp(r"stopp?ed|inactive|(not|n't|no|without|never)\b.*\border|order\w*\b.*\b(nahi|nahin|nai|band)\b|\b(nahi|nahin|nai)\b.*\border");
final _dues = RegExp(r'\b(owe[sd]?|owing|outstanding|balances?|overdue|dues?|udha+r|baqaya|baqi|unpaid)\b');
final _bookers = RegExp(r'\b(bookers?|salesm[ae]n|staff|team)\b');
final _products = RegExp(r'\b(products?|items?|maal|cheez\w*)\b');
final _sales = RegExp(r'\b(sales?|sold|sell|farokht|bikri|revenue|invoices?|recover\w*|wasooli|vasooli)\b');
final _slow = RegExp(r'\b(slow\w*|worst|least|lowest|kam)\b');
// Breakdowns and days there is no report for yet.
final _otherBreakdown = RegExp(r'\b(shops?|customers?|duka+n\w*|areas?)\b');
final _otherDays = RegExp(
    r'\b(years?|saal|quarters?|tomorrow|jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|in may|june?|july?|aug(ust)?|sep(tember)?|oct(ober)?|nov(ember)?|dec(ember)?)\b'
    r'|\d+\s*(days?|weeks?|months?|din|haft\w*|mahin\w*)|\b20\d\d\b|\d[/-]\d');

final _advice = RegExp(r"\b(suggest\w*|advi[cs]e|mashwar\w*|mashvar\w*|tips|strateg\w*)\b"
    r'|\b(how|kaise|kaisay|kese|kesay|kesy|kaisy)\b.*\b(grow|improve|increase|boost|better|barh\w*|behtar|behter)\b');

AskPeriod? _period(String q) {
  final last = RegExp(r'\b(last|previous|pichh?l[aei]|guzishta)\b').hasMatch(q);
  if (RegExp(r'\b(yesterday|kal)\b').hasMatch(q)) return AskPeriod.yesterday;
  if (RegExp(r'\b(today|aa?j)\b').hasMatch(q)) return AskPeriod.today;
  if (RegExp(r'\b(week|haft\w*)\b').hasMatch(q)) return last ? AskPeriod.lastWeek : AskPeriod.thisWeek;
  if (RegExp(r'\b(month|mahin\w*)\b').hasMatch(q)) return last ? AskPeriod.lastMonth : AskPeriod.thisMonth;
  return null;
}

int _quietDays(String q) {
  final m = RegExp(r'(\d{1,3})\s*(days?|din|weeks?|haft\w*|months?|mahin\w*)').firstMatch(q);
  if (m != null) {
    final n = int.parse(m[1]!), unit = m[2]!;
    final days = n * (unit.startsWith('d') ? 1 : unit.startsWith('w') || unit.startsWith('h') ? 7 : 30);
    return days < 1 ? 1 : days;
  }
  return switch (_period(q)) {
    AskPeriod.today => 1,
    AskPeriod.yesterday => 2,
    AskPeriod.thisWeek || AskPeriod.lastWeek => 7,
    _ => 30,
  };
}

const _everyday = {'the', 'and', 'market', 'area', 'town', 'road', 'block', 'phase', 'sector', 'city', 'old', 'new', 'main', 'booker', 'admin', 'office', 'shop', 'sale', 'sales', 'order', 'team'};

/// The question names one area, booker, shop or product. There is only a figure for the whole
/// company, so it must not be given as if it were theirs.
bool namesOne(String question, AskBusiness b) {
  List<String> words(String s) => s.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty).toList();
  final q = words(question);
  final text = ' ${q.join(' ')} ';
  bool whole(String name) {
    final n = words(name).join(' ');
    return n.length >= 3 && !_everyday.contains(n) && text.contains(' $n ');
  }

  final asked = q.toSet();
  bool part(String name) => words(name).any((w) => w.length >= 3 && !_everyday.contains(w) && asked.contains(w));
  return b.bookers.values.any(part) || {for (final s in b.shops) s.area}.any(part) || b.shops.any((s) => whole(s.name)) || b.products.any(whole);
}

AskQuery? understandWords(String question) {
  final q = question.toLowerCase().replaceAll('’', "'");
  if (_advice.hasMatch(q)) return const AskQuery(AskTopic.advice);
  if (_stopped.hasMatch(q)) return AskQuery(AskTopic.stopped, days: _quietDays(q));
  if (_dues.hasMatch(q)) return const AskQuery(AskTopic.dues);
  if (_otherDays.hasMatch(q) || _otherBreakdown.hasMatch(q)) return null;
  final period = _period(q) ?? AskPeriod.thisMonth;
  if (_bookers.hasMatch(q)) return AskQuery(AskTopic.bookers, period: period);
  if (_products.hasMatch(q)) return AskQuery(AskTopic.products, period: period, slowest: _slow.hasMatch(q));
  if (_sales.hasMatch(q)) return AskQuery(AskTopic.sales, period: period);
  return null;
}
