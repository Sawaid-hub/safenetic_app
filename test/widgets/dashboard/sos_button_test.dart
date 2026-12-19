import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenetic_app/widgets/dashboard/sos_button.dart';

void main() {
  testWidgets('SosButton renders correctly and responds to tap',
      (WidgetTester tester) async {
    bool tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SosButton(
              onTap: () {
                tapped = true;
              },
            ),
          ),
        ),
      ),
    );

    // Verify it renders the SOS text
    expect(find.text('SOS'), findsOneWidget);

    // Tap the button
    await tester.tap(find.byType(GestureDetector).first);
    await tester.pumpAndSettle();

    expect(tapped, isTrue);

    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
