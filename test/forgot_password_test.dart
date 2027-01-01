// Login help at a booker's secondary email: what counts as an email, the saved field, and the
// email the admin sends.
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/auth/screens/forgot_password.dart';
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

  test('the email to a booker carries their login, or says the password is not saved yet', () {
    String mail(String password) => loginDetailsEmail(
        name: 'naeem',
        username: 'naeem',
        email: 'naeem.dsf8@gmail.com',
        password: password,
        company: 'A.N Agency',
        adminName: 'Saad');
    expect(mail('abc123'), contains('Password: abc123'));
    expect(mail('abc123'), contains('for A.N Agency'));
    expect(mail(''), contains('Password: not saved yet'));
  });

  test('the email app link keeps spaces, new lines and symbols intact', () {
    final link = mailtoLink('me+x@shop.pk', 'Your login', 'a b\n&c=d');
    expect(link, startsWith('mailto:me%2Bx%40shop.pk?subject=Your%20login&body='));
    expect(Uri.decodeComponent(link.split('body=').last), 'a b\n&c=d');
  });
}
