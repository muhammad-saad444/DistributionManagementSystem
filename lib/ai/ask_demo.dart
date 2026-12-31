// The "Ask depotOS AI" demo on its own: made-up data, no sign-in, no database. The app doesn't use
// this file; start it with: flutter build web -t lib/ai/ask_demo.dart
import 'package:flutter/material.dart';

import '../ui/app_theme.dart';
import 'ask_screen.dart';
import 'ask_words.dart';
import 'sample_business.dart';

void main() {
  final business = sampleBusiness(DateTime.now());
  WidgetsFlutterBinding.ensureInitialized(); // before the theme, which loads its font
  runApp(MaterialApp(
    title: 'Ask depotOS AI (demo)',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    home: AskScreen(
      business: () => business,
      understand: (q) async => namesOne(q, business) ? null : understandWords(q),
      notice: "Demo: made-up shops and sales. Claude isn't connected here.",
    ),
  ));
}
