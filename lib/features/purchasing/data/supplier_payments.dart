// Paying a supplier, with proof.
//
// Every payment needs proof before it is saved:
//   - Bank transfer / JazzCash / Easypaisa: the transaction ID and a screenshot or receipt.
//   - Cheque: the cheque number, bank and date, and a photo of the cheque. It stays `issued`
//     until the office marks it cleared; a bounced cheque no longer counts as paid.
//   - Cash: who at the supplier received it, and a photo of their signed receipt.
// The payment names the bills it pays (oldest first by default), so each bill shows as paid,
// part paid or unpaid.
//
// The proof file (a photo, shrunk to about 150 KB, or a PDF up to 900 KB) is kept in its own
// `payment_proofs` document, so lists of payments stay small; it is opened only when someone views it.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/purchasing/data/photo_shrink_stub.dart' if (dart.library.js_interop) 'package:an_agency/features/purchasing/data/photo_shrink_web.dart';

const supplierPayMethods = ['Cash', 'Bank transfer', 'JazzCash / Easypaisa', 'Cheque'];

bool isTransfer(String method) => method == 'Bank transfer' || method == 'JazzCash / Easypaisa';

/// The biggest proof file kept (a Firestore document holds up to 1 MB).
const maxProofBytes = 900 * 1024;

class ProofFile {
  final Uint8List bytes;
  final String name;
  final String type; // image/jpeg or application/pdf
  const ProofFile(this.bytes, this.name, this.type);

  bool get isPdf => type == 'application/pdf';
}

/// Why a proof file can't be used.
class ProofProblem implements Exception {
  final String message;
  const ProofProblem(this.message);
  @override
  String toString() => message;
}

/// Lets the user take or pick a photo / screenshot (phones offer the camera too), or a PDF.
/// Photos are shrunk; null if they cancel.
Future<ProofFile?> pickProof({bool pdf = false}) async {
  final f = pdf
      ? await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf'])
      : await FilePicker.pickFile(type: FileType.image);
  if (f == null) return null;
  return prepareProof(await f.readAsBytes(), f.name);
}

/// A picked file made ready to keep, without freezing the screen: in the browser the browser
/// shrinks the photo; on phones and Windows it's done in the background.
Future<ProofFile> prepareProof(Uint8List bytes, String name) async {
  if (name.toLowerCase().endsWith('.pdf')) return proofFromBytes(bytes, name);
  if (kIsWeb) {
    final base = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
    for (final (side, quality) in _sizes) {
      final jpg = await shrinkPhoto(bytes, side: side, quality: quality / 100);
      if (jpg == null) throw const ProofProblem("That file isn't a photo or PDF the app can read.");
      if (jpg.length <= maxProofBytes) return ProofFile(jpg, '$base.jpg', 'image/jpeg');
    }
    throw const ProofProblem('That photo is too big. Try a smaller one.');
  }
  return compute(_proofFromBytes, (bytes, name));
}

ProofFile _proofFromBytes((Uint8List, String) f) => proofFromBytes(f.$1, f.$2);

/// Long edge in pixels and JPEG quality, tried in turn until the photo fits.
const _sizes = [(1600, 75), (1200, 65), (900, 55)];

/// A picked file made ready to keep: photos are turned the right way up, resized and saved as JPEG.
ProofFile proofFromBytes(Uint8List bytes, String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.pdf')) {
    if (bytes.length > maxProofBytes) {
      throw const ProofProblem('That PDF is too big (over 900 KB). Attach a screenshot or photo instead.');
    }
    return ProofFile(bytes, name, 'application/pdf');
  }
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const ProofProblem("That file isn't a photo or PDF the app can read.");
  final image = img.bakeOrientation(decoded); // phone photos: the right way up
  for (final (side, quality) in _sizes) {
    final small = image.width > side || image.height > side
        ? img.copyResize(image, width: image.width >= image.height ? side : null, height: image.height > image.width ? side : null)
        : image;
    final jpg = Uint8List.fromList(img.encodeJpg(small, quality: quality));
    if (jpg.length <= maxProofBytes) {
      final base = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
      return ProofFile(jpg, '$base.jpg', 'image/jpeg');
    }
  }
  throw const ProofProblem('That photo is too big. Try a smaller one.');
}

/// What's missing before a payment can be saved, or null when it's complete.
String? paymentProblem({
  required String method,
  required num amount,
  String reference = '',
  String chequeNo = '',
  String chequeBank = '',
  DateTime? chequeDate,
  String receivedBy = '',
  ProofFile? proof,
}) {
  if (amount <= 0) return 'Enter an amount above zero';
  if (!supplierPayMethods.contains(method)) return 'Choose how it was paid';
  if (isTransfer(method) && reference.trim().isEmpty) return 'Enter the transaction ID';
  if (method == 'Cheque') {
    if (chequeNo.trim().isEmpty) return 'Enter the cheque number';
    if (chequeBank.trim().isEmpty) return "Enter the cheque's bank";
    if (chequeDate == null) return "Choose the cheque's date";
  }
  if (method == 'Cash' && receivedBy.trim().isEmpty) return 'Enter who received the cash';
  if (proof == null) {
    return switch (method) {
      'Cheque' => 'Attach a photo of the cheque',
      'Cash' => 'Attach a photo of the signed receipt',
      _ => 'Attach the transfer screenshot or receipt',
    };
  }
  return null;
}

/// Spreads [amount] over [bills] (with what is still due on each) in the order given.
/// What's left over is an advance and pays future bills.
List<BillShare> splitOverBills(num amount, List<(Purchase, num)> bills) {
  final out = <BillShare>[];
  var left = amount;
  for (final (bill, due) in bills) {
    if (left <= 0) break;
    if (due <= 0) continue;
    final take = left < due ? left : due;
    out.add(BillShare(bill.id, bill.billNo, take));
    left -= take;
  }
  return out;
}

String _who() => FirebaseAuth.instance.currentUser?.email ?? '';

/// Saves a payment with its proof (one batch). Returns the payment's id.
Future<String> saveSupplierPayment({
  required Supplier supplier,
  required num amount,
  required DateTime date,
  required String method,
  required ProofFile proof,
  List<BillShare> bills = const [],
  String reference = '',
  String fromAccount = '',
  String chequeNo = '',
  String chequeBank = '',
  DateTime? chequeDate,
  String receivedBy = '',
  String note = '',
}) async {
  final problem = paymentProblem(
    method: method,
    amount: amount,
    reference: reference,
    chequeNo: chequeNo,
    chequeBank: chequeBank,
    chequeDate: chequeDate,
    receivedBy: receivedBy,
    proof: proof,
  );
  if (problem != null) throw ProofProblem(problem);
  final pay = companyCol('supplier_payments').doc();
  final proofRef = companyCol('payment_proofs').doc();
  final batch = FirebaseFirestore.instance.batch()
    ..set(proofRef, {
      'data': Blob(proof.bytes),
      'name': proof.name,
      'type': proof.type,
      'size': proof.bytes.length,
      'paymentId': pay.id,
      'supplierId': supplier.id,
      'by': _who(),
      'createdAt': FieldValue.serverTimestamp(),
    })
    ..set(pay, {
      'supplierId': supplier.id,
      'supplierName': supplier.name,
      'amount': amount,
      'date': Timestamp.fromDate(date),
      'method': method,
      'note': note.trim(),
      if (isTransfer(method)) 'reference': reference.trim(),
      if (isTransfer(method) && fromAccount.trim().isNotEmpty) 'fromAccount': fromAccount.trim(),
      if (method == 'Cheque') ...{
        'chequeNo': chequeNo.trim(),
        'chequeBank': chequeBank.trim(),
        'chequeDate': Timestamp.fromDate(chequeDate!),
        'status': 'issued',
      },
      if (method == 'Cash') 'receivedBy': receivedBy.trim(),
      'proofId': proofRef.id,
      'proofName': proof.name,
      'proofType': proof.type,
      'bills': [for (final b in bills) b.toMap()],
      'by': _who(),
      'createdAt': FieldValue.serverTimestamp(),
    });
  await batch.commit();
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.create,
    refId: pay.id,
    title: 'Payment to ${supplier.name}',
    amount: amount.toDouble(),
    changes: [
      AuditChange('Method', '', method),
      if (reference.trim().isNotEmpty) AuditChange('Transaction ID', '', reference.trim()),
      if (chequeNo.trim().isNotEmpty) AuditChange('Cheque', '', '${chequeNo.trim()} · ${chequeBank.trim()}'),
      if (receivedBy.trim().isNotEmpty) AuditChange('Received by', '', receivedBy.trim()),
      for (final b in bills) AuditChange(b.billNo.isEmpty ? 'Bill' : 'Bill ${b.billNo}', '', auditValue(b.amount)),
    ],
  );
  return pay.id;
}

/// A cheque given to a supplier has cleared, or bounced (then it no longer counts as paid).
Future<void> setSupplierChequeStatus(SupplierPayment p, {required bool cleared, String note = ''}) async {
  await companyCol('supplier_payments').doc(p.id).update({
    'status': cleared ? 'cleared' : 'bounced',
    'statusAt': FieldValue.serverTimestamp(),
    'statusBy': _who(),
    if (note.trim().isNotEmpty) 'statusNote': note.trim(),
  });
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.edit,
    refId: p.id,
    title: 'Cheque ${p.chequeNo} to ${p.supplierName}',
    amount: p.amount.toDouble(),
    changes: [AuditChange('Status', 'issued', cleared ? 'cleared' : 'bounced')],
    reason: note.trim(),
  );
}

/// The proof saved with a payment, or null.
Future<ProofFile?> loadProof(String proofId) async {
  if (proofId.isEmpty) return null;
  try {
    final m = (await companyCol('payment_proofs').doc(proofId).get()).data();
    final data = m?['data'];
    if (data is! Blob) return null;
    return ProofFile(data.bytes, '${m?['name'] ?? 'proof'}', '${m?['type'] ?? 'image/jpeg'}');
  } catch (e) {
    debugPrint('Proof $proofId: $e');
    return null;
  }
}
