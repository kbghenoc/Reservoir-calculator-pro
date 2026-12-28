
import 'package:flutter_test/flutter_test.dart';
import 'package:reservoir_calculator_pro/main.dart';

void main() {
  testWidgets('Reservoir Calculator Pro démarre',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ReservoirApp());

    expect(find.byType(ReservoirApp), findsOneWidget);
  });
}
