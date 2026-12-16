import 'package:flutter_test/flutter_test.dart';
import 'package:instancing_benchmark/main.dart';
import 'package:instancing_benchmark/scenarios.dart';

void main() {
  for (final Scenario scenario in Scenario.values) {
    testWidgets('${scenario.name} renders without errors', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        BenchmarkApp(
          config: BenchConfig(
            auto: false,
            shapeCount: 200,
            warmup: Duration.zero,
            measure: Duration.zero,
            scenarios: <Scenario>[scenario],
            label: 'test',
            outputPath: null,
          ),
        ),
      );
      // Advance the animation a few frames.
      for (int i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.takeException(), isNull);
      expect(find.text(scenario.name), findsOneWidget);
      expect(find.text('test'), findsOneWidget);
    });
  }
}
