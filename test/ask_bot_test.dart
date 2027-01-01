// The robot on the dashboard: dances and talks, rests, starts again, and can be sent away.
import 'package:an_agency/features/ask_ai/screens/ask_bot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => AskBot.closed = false);

  Widget app(VoidCallback onTap, {bool still = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: const Size(320, 600), disableAnimations: still),
          child: Scaffold(body: Stack(children: [Positioned(right: 12, bottom: 10, child: AskBot(onTap: onTap))])),
        ),
      );
  double bubble(WidgetTester t) => t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

  testWidgets('talks while dancing, rests without redrawing, then starts again', (t) async {
    var opened = 0;
    await t.pumpWidget(app(() => opened++));
    expect(bubble(t), 0);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(bubble(t), 1);
    expect(find.text('Ask me anything!'), findsOneWidget);
    expect(find.text("I'm here to help you."), findsOneWidget);
    expect(t.hasRunningAnimations, isTrue);

    await t.pump(const Duration(seconds: 8));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(bubble(t), 0);
    expect(t.hasRunningAnimations, isFalse);

    await t.tap(find.bySemanticsLabel('Ask depotOS'));
    expect(opened, 1);

    await t.pump(AskBot.rest);
    await t.pump();
    expect(bubble(t), 1);
    await t.tap(find.text('Ask me anything!'));
    expect(opened, 2);
  });

  testWidgets('stays away once closed', (t) async {
    await t.pumpWidget(app(() {}));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byTooltip('Hide'));
    await t.pump();
    expect(find.text('Ask me anything!'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(() {}));
    await t.pump(const Duration(seconds: 60));
    expect(find.text('Ask me anything!'), findsNothing);
  });

  testWidgets('talks but does not dance on a device set to reduce motion', (t) async {
    await t.pumpWidget(app(() {}, still: true));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(bubble(t), 1);
    expect(t.hasRunningAnimations, isFalse);
  });
}
