import 'package:flutter/material.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/signed_in.dart';
import 'package:an_agency/features/invoices/data/invoices_data.dart';
import 'package:an_agency/features/users/data/logins.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:an_agency/features/invoices/screens/invoice_detail.dart';

// ---------------------------------------------------------------------------
// Same design tokens used across the rest of the app. Worth pulling into a
// shared lib/design_tokens.dart at some point instead of duplicating this
// class per file.
// ---------------------------------------------------------------------------
class _Tokens {
  static Color get navySlate => AppColors.navyMid;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get textPrimary => AppColors.text;
  static Color get textSecondary => AppColors.muted;
  static Color get border => AppColors.border;
  static Color get error => AppColors.red;
  static Color get navySlateBg => AppColors.blueBg;

  static TextStyle display({double size = 18, Color? color, FontWeight w = FontWeight.w600}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary, height: 1.2);

  static TextStyle body({double size = 13, Color? color, FontWeight w = FontWeight.w400}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary);
}

class InvoiceMenuPage extends StatefulWidget {
  const InvoiceMenuPage({super.key});

  @override
  State<InvoiceMenuPage> createState() => _InvoiceMenuPageState();
}

class _InvoiceMenuPageState extends State<InvoiceMenuPage> {
  String? loggedEmail;

  // The newest first, 50 at a time: a booker can have over a thousand.
  int _limit = 50;
  Stream<List<SavedInvoice>>? _list;
  Stream<List<SavedInvoice>> get _stream => _list ??= watchInvoicesOf(loggedEmail, limit: _limit);

  Widget _showOlder() => Center(
        child: TextButton(
          onPressed: () => setState(() {
            _limit += 50;
            _list = null;
          }),
          child: const Text('Show older'),
        ),
      );

  @override
  void initState() {
    super.initState();
    _loadUserSession();
  }

  Future<void> _loadUserSession() async {
    final user = signedIn;
    if (user == null) return;

    final login = await readLogin(user.uid);
    if (login == null || !mounted) return;
    setState(() => loggedEmail = login['email']);
  }

  @override
  Widget build(BuildContext context) {
    if (loggedEmail == null) {
      return Scaffold(
        backgroundColor: _Tokens.bg,
        body: Center(child: CircularProgressIndicator(color: _Tokens.amber)),
      );
    }

    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        title: Text(
          'My Invoices',
          style: _Tokens.display(size: 18, color: AppColors.text),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        elevation: 0,
      ),
      body: StreamBuilder<List<SavedInvoice>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Text(
                  "Error: ${snapshot.error}",
                  textAlign: TextAlign.center,
                  style: _Tokens.body(color: _Tokens.error),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return Center(child: CircularProgressIndicator(color: _Tokens.amber));
          }

          final docs = snapshot.data!;
          if (docs.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.receipt_long_outlined, size: 48, color: _Tokens.textSecondary),
                  const SizedBox(height: 12),
                  Text("No invoices found.", style: _Tokens.body(color: _Tokens.textSecondary)),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length + (docs.length >= _limit ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == docs.length) return _showOlder();
              final data = docs[index].data;
              final String docId = docs[index].id; // <--- CAPTURE DOC ID

              final grandTotal = data['grandTotal'];
              final amountLabel = grandTotal is num
                  ? 'PKR ${grandTotal.toStringAsFixed(2)}'
                  : null;

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _Tokens.border),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6, offset: const Offset(0, 2)),
                  ],
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  leading: CircleAvatar(
                    backgroundColor: _Tokens.navySlateBg,
                    child: Icon(Icons.receipt_long, color: _Tokens.navySlate),
                  ),
                  title: Text(
                    data['customer'] ?? "Unknown",
                    style: _Tokens.display(size: 15),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      "Invoice #${data['invoiceNumber']} · ${data['salesDate']}",
                      style: _Tokens.body(color: _Tokens.textSecondary),
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (amountLabel != null)
                        Text(amountLabel, style: _Tokens.body(w: FontWeight.w700, color: _Tokens.textPrimary)),
                      const SizedBox(width: 6),
                      Icon(Icons.arrow_forward_ios, size: 14, color: _Tokens.textSecondary),
                    ],
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => InvoiceDetailPage(
                        invoiceData: data,
                        docId: docId, // <--- PASS DOC ID
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}