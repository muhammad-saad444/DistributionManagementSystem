// The office's screens, downloaded together after sign-in (see account/screens_loader.dart).
import 'package:flutter/material.dart';

import '../account/company_setup_screen.dart';
import '../account/console_screen.dart';
import 'admin_home.dart';

Widget adminHome() => const AdminHome();

Widget consoleScreen({required VoidCallback onSignOut}) => ConsoleScreen(onSignOut: onSignOut);

Widget companySetupScreen({required String ownerName, required VoidCallback onDone, required VoidCallback onSkip}) =>
    CompanySetupScreen(ownerName: ownerName, onDone: onDone, onSkip: onSkip);
