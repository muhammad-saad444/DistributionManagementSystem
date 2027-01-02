// The folder rule in README.md: screens don't talk to Firebase, only data/ and providers/ do.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Older screens that still do. Take a line out when its database code has moved to data/; don't add any.
const _stillDirect = {
  'areas/screens/add_areas.dart',
  'areas/screens/allocate_areas.dart',
  'auth/screens/auth_screen.dart',
  'auth/screens/forgot_password.dart',
  'company/screens/console_screen.dart',
  'company/screens/settings_screen.dart',
  'crm/screens/crm_customers_page.dart',
  'customers/screens/add_shop_screen.dart',
  'customers/screens/allocate_customer.dart',
  'dashboard/screens/booker_dashboard.dart',
  'deliveries/screens/deliveries_screen.dart',
  'dsr/screens/dsr_detail.dart',
  'dsr/screens/dsr_menu.dart',
  'dsr/screens/dsr_screen.dart',
  'dsr/screens/user_dsr_report_screen.dart',
  'hr/screens/hr_attendance.dart',
  'inventory/screens/products_transaction_screen.dart',
  'inventory/screens/stock_management.dart',
  'load_sheets/screens/load_sheet_menu.dart',
  'load_sheets/screens/load_sheet_screen.dart',
  'orders/screens/my_orders_page.dart',
  'products/screens/product_list_screen.dart',
  'users/screens/users_screen.dart',
};

void main() {
  final firebase = RegExp(r"import 'package:(cloud_firestore|firebase_auth|firebase_storage)/|companyCol\(");

  test('screens leave the database to data/', () {
    final direct = <String>{};
    for (final f in Directory('lib/features').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll(r'\', '/').replaceFirst('lib/features/', '');
      if (path.contains('/screens/') && firebase.hasMatch(f.readAsStringSync())) direct.add(path);
    }
    expect(direct.difference(_stillDirect), isEmpty, reason: 'Move the database code to the feature\'s data/ folder');
    expect(_stillDirect.difference(direct), isEmpty, reason: 'Done: take these off the list');
  });
}
