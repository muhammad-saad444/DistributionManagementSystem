// Basic checks that need no Firebase: company ids and the module list.
import 'package:an_agency/core/account/account.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a company id comes from its name', () {
    expect(companyIdFor('Bridge Asia'), 'bridge-asia');
    expect(companyIdFor('  XYZ Traders (Pvt) Ltd. '), 'xyz-traders-pvt-ltd');
  });

  test('every module has a label', () {
    for (final m in allModules) {
      expect(moduleLabel(m), isNot(m), reason: m);
    }
  });
}
