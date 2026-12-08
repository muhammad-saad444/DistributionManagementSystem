// Password reset links at a booker's secondary email: what counts as an email, and the saved field.
import 'package:an_agency/account/account.dart';
import 'package:an_agency/account/forgot_password.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only real-looking emails are taken', () {
    expect(looksLikeEmail('naeem.dsf8@gmail.com'), isTrue);
    expect(looksLikeEmail('  ali@shop.pk '), isTrue);
    expect(looksLikeEmail('naeem'), isFalse);
    expect(looksLikeEmail('naeem@gmail'), isFalse);
    expect(looksLikeEmail('a b@c.com'), isFalse);
    expect(looksLikeEmail(''), isFalse);
  });

  test('a user has no secondary email until an admin saves one', () {
    const u = AppUser(uid: 'n8', companyId: 'c', role: Role.booker, status: UserStatus.active, name: 'naeem', email: 'n@x.com');
    expect(u.recoveryEmail, '');
  });
}
