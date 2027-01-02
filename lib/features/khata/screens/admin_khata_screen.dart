import 'package:an_agency/core/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:an_agency/features/khata/screens/khata.dart';
import 'package:an_agency/features/users/data/logins.dart';

/// Admin panel → Khata: pick a booker by name and see their khata, read-only.
class AdminKhataScreen extends StatefulWidget {
  const AdminKhataScreen({super.key});

  @override
  State<AdminKhataScreen> createState() => _AdminKhataScreenState();
}

class _AdminKhataScreenState extends State<AdminKhataScreen> {
  static Color get _navy => AppColors.navy;
  static Color get _bg => AppColors.bg;
  static Color get _border => AppColors.border;
  static Color get _amber => AppColors.amber;
  static Color get _muted => AppColors.muted;

  List<Map<String, String>> _bookers = [];
  bool _loading = true;
  String? _selectedUid;

  @override
  void initState() {
    super.initState();
    _loadBookers();
  }

  Future<void> _loadBookers() async {
    try {
      final list = [
        for (final m in await readLogins(bookersOnly: true))
          if (m['uid']!.isNotEmpty)
            {'uid': m['uid']!, 'name': m['username']!.isNotEmpty ? m['username']! : m['email']!, 'email': m['email']!},
      ]
        ..sort((a, b) => a['name']!.toLowerCase().compareTo(b['name']!.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _bookers = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<String, String>? selected;
    for (final b in _bookers) {
      if (b['uid'] == _selectedUid) selected = b;
    }
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        elevation: 0,
        title: Text('Khata', style: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 18, color: AppColors.text)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
            child: _loading
                ? LinearProgressIndicator(color: _navy)
                : DropdownButtonFormField<String>(
                    initialValue: _selectedUid,
                    isExpanded: true,
                    hint: Text('Select a booker to see their khata', style: GoogleFonts.inter(color: _muted, fontSize: 13)),
                    decoration: InputDecoration(
                      labelText: 'Booker',
                      labelStyle: GoogleFonts.inter(color: _muted),
                      filled: true,
                      fillColor: AppColors.surface,
                      isDense: true,
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _border)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _amber, width: 1.5)),
                    ),
                    items: _bookers
                        .map((b) => DropdownMenuItem(
                              value: b['uid'],
                              child: Text('${b['name']}  ·  ${b['email']}', overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 13)),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedUid = v),
                  ),
          ),
          Expanded(
            child: selected == null
                ? Center(
                    child: Text(
                      _bookers.isEmpty && !_loading ? 'No bookers found' : 'Select a booker above',
                      style: GoogleFonts.inter(color: _muted),
                    ),
                  )
                : KhataView(
                    key: ValueKey(selected['uid']),
                    userId: selected['uid']!,
                    bookerName: selected['name']!,
                    readOnly: true,
                  ),
          ),
        ],
      ),
    );
  }
}
