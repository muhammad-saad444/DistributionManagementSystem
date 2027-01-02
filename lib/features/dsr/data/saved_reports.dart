// Saved DSRs (`dsr_reports`) and load sheets (`load_sheets`): one a day per booker, saved the same
// way, and listed together in the office.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/data/saved_doc.dart';

enum ReportKind {
  dsr('dsr_reports'),
  loadSheet('load_sheets');

  final String _collection;
  const ReportKind(this._collection);
}

/// The day a report is for, as it is saved (yyyy-MM-dd).
String reportDay(DateTime day) => DateFormat('yyyy-MM-dd').format(day);

/// A day the way invoices write their Sales Date (dd-MM-yyyy).
String salesDayText(DateTime day) => DateFormat('dd-MM-yyyy').format(day);

/// Where a booker's report for [day] (yyyy-MM-dd) is saved.
DocumentReference<Map<String, dynamic>> reportRef(ReportKind kind, String day, String userId) =>
    companyCol(kind._collection).doc('${day}__$userId');

/// Which reports the office's list shows: everyone's, or one booker's; all dates, or one day.
class ReportFilter {
  final ReportKind kind;
  final String? userId;
  final DateTime? day;
  const ReportFilter(this.kind, {this.userId, this.day});

  /// Newest first.
  Query<Map<String, dynamic>> get query {
    Query<Map<String, dynamic>> q = companyCol(kind._collection);
    if (userId != null) q = q.where('userId', isEqualTo: userId);
    if (day case final d?) q = q.where('dateStr', isEqualTo: reportDay(d));
    return q.orderBy('generatedAt', descending: true);
  }
}

/// The newest [limit] reports of the login [email], kept up to date.
Stream<List<SavedDoc>> watchReportsOf(ReportKind kind, String? email, {required int limit}) => watchAll(companyCol(kind._collection)
    .where('userEmail', isEqualTo: email)
    .orderBy('generatedAt', descending: true)
    .limit(limit));
