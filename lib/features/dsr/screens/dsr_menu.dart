import 'package:flutter/material.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/signed_in.dart';
import 'package:an_agency/core/data/saved_doc.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';
import 'package:an_agency/features/users/data/logins.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:an_agency/features/dsr/screens/dsr_detail.dart'; // Ensure this matches your filename

// Delete this block and import your shared _Tokens file if you already have one.
class _Tokens {
  static Color get navy => AppColors.navy;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get border => AppColors.border;
  static Color get textDark => AppColors.text;
  static Color get muted => AppColors.muted;
}

class DsrMenuPage extends StatefulWidget {
  const DsrMenuPage({super.key});

  @override
  State<DsrMenuPage> createState() => _DsrMenuPageState();
}

class _DsrMenuPageState extends State<DsrMenuPage> {
  String? loggedEmail;

  // The newest first, 50 at a time: a booker can have over a thousand.
  int _limit = 50;
  Stream<List<SavedDoc>>? _list;
  Stream<List<SavedDoc>> get _stream => _list ??= watchReportsOf(ReportKind.dsr, loggedEmail, limit: _limit);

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
    _loadLoggedUserEmail();
  }

  Future<void> _loadLoggedUserEmail() async {
    final user = signedIn;
    if (user == null) return;

    final login = await readLogin(user.uid);
    loggedEmail = login != null ? login['email'] : user.email; // the login itself if it has no session
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (loggedEmail == null) {
      return Scaffold(
        backgroundColor: _Tokens.bg,
        appBar: _appBar(),
        body: Center(child: CircularProgressIndicator(color: _Tokens.navy)),
      );
    }

    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: _appBar(),
      body: StreamBuilder<List<SavedDoc>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return _stateMessage(
              icon: Icons.error_outline,
              title: "Error loading reports",
              subtitle: "${snap.error}",
            );
          }
          if (!snap.hasData) {
            return Center(child: CircularProgressIndicator(color: _Tokens.navy));
          }

          final docs = snap.data!;
          if (docs.isEmpty) {
            return _stateMessage(
              icon: Icons.description_outlined,
              title: "No reports found",
              subtitle: "DSRs you generate will show up here.",
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
            itemCount: docs.length + (docs.length >= _limit ? 1 : 0),
            separatorBuilder: (context, index) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              if (index == docs.length) return _showOlder();
              final data = docs[index].data;

              // Logic aligned with your reference model
              final List<dynamic> rows = data['rows'] ?? [];
              int invoiceCount = rows.length;
              double totalQty = 0;

              for (var row in rows) {
                final productQtyMap = row['productQty'] as Map? ?? {};
                productQtyMap.forEach((_, qty) {
                  if (qty is num) {
                    totalQty += qty.toDouble();
                  }
                });
              }

              return _dsrTile(
                dateStr: "${data['dateStr'] ?? 'N/A'}",
                invoiceCount: "$invoiceCount",
                qty: totalQty.toStringAsFixed(0),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => DsrDetailPage(data: data)),
                ),
              );
            },
          );
        },
      ),
    );
  }

  AppBar _appBar() {
    return AppBar(
      elevation: 0,
      centerTitle: false,
      title: Text(
        "DSR Reports",
        style: GoogleFonts.inter(
          fontWeight: FontWeight.w600,
          fontSize: 18,
          color: AppColors.text,
        ),
      ),
    );
  }

  Widget _dsrTile({
    required String dateStr,
    required String invoiceCount,
    required String qty,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _Tokens.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _Tokens.amber.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.description_outlined, color: _Tokens.amber, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "DSR — $dateStr",
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        color: _Tokens.textDark,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        _statChip("Invoices", invoiceCount),
                        _statChip("Qty", qty),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: _Tokens.muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statChip(String label, String value) {
    return RichText(
      text: TextSpan(
        style: GoogleFonts.inter(fontSize: 12, color: _Tokens.muted),
        children: [
          TextSpan(text: "$label: "),
          TextSpan(
            text: value,
            style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: _Tokens.navy),
          ),
        ],
      ),
    );
  }

  Widget _stateMessage({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: _Tokens.navy.withOpacity(0.06),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 40, color: _Tokens.navy.withOpacity(0.6)),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              fontSize: 15,
              color: _Tokens.textDark,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 13, color: _Tokens.muted),
          ),
        ],
      ),
    );
  }
}