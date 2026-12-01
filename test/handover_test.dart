// Handing a booker's areas and shops to another booker: lists are merged without repeats.
import 'package:an_agency/account/handover.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the new booker keeps their own areas and gains the old booker's, without repeats", () {
    expect(mergeNames(['Saddar', 'Gulberg'], ['gulberg ', 'Model Town', 'Saddar']), ['Saddar', 'Gulberg', 'Model Town']);
  });

  test('empty names are dropped', () {
    expect(mergeNames(const [], ['', '  ', 'DHA']), ['DHA']);
    expect(mergeNames(const [], const []), isEmpty);
  });
}
