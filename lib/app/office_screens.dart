// The office's screens, downloaded together after sign-in (see app/screens_loader.dart).
import 'package:flutter/material.dart';

import 'package:an_agency/features/company/screens/company_setup_screen.dart';
import 'package:an_agency/features/company/screens/console_screen.dart';
import 'package:an_agency/app/admin_home.dart';

Widget adminHome() => const AdminHome();

Widget consoleScreen({required VoidCallback onSignOut}) => ConsoleScreen(onSignOut: onSignOut);

Widget companySetupScreen({required String ownerName, required VoidCallback onDone, required VoidCallback onSkip}) =>
    CompanySetupScreen(ownerName: ownerName, onDone: onDone, onSkip: onSkip);
