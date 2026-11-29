import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:giantesswaltz_app/thread_post_options.dart';

ThreadPostField field(
  String name,
  String kind, {
  bool required = false,
  Map<String, String> choices = const {},
  List<String> values = const [],
  String help = '',
}) => ThreadPostField.fromJson({
  'name': name,
  'label': name,
  'kind': kind,
  'required': required,
  'choices': choices,
  'values': values,
  'help': help,
});

void main() {
  test('template switches retain only choices present in the new template', () {
    final old = field(
      'theme',
      'checkbox',
      choices: {'4': 'A', '15': 'B'},
      values: ['15', '4'],
    );
    final next = field(
      'theme',
      'checkbox',
      choices: {'4': 'A', '21': 'C'},
      required: true,
    )..retainFrom(old);
    expect(next.submissionValues, ['4']);
    final missing = field(
      'theme',
      'checkbox',
      choices: {'21': 'C'},
      required: true,
    )..retainFrom(next);
    expect(missing.error, isNotNull);
    final manual = field(
      'tags',
      'tags',
      values: ['alpha，beta  alpha'],
      help: '最多可填写 2 个',
    );
    expect(manual.submissionValues, ['alpha,beta']);
    expect(manual.error, isNull);
    manual.values = ['alpha beta gamma'];
    expect(manual.error, isNotNull);
  });

  testWidgets('choice chips use readable light theme text colors', (
    tester,
  ) async {
    final theme = field('theme', 'checkbox', choices: {'1': 'choice A'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ThreadOptionsSheet(fields: [theme])),
      ),
    );

    final sheetContext = tester.element(find.byType(ThreadOptionsSheet));
    final scheme = Theme.of(sheetContext).colorScheme;
    final label = tester.widget<Text>(find.text('choice A'));
    expect(label.style?.color, scheme.onSurface);

    await tester.tap(find.text('choice A'));
    await tester.pump();
    final selectedLabel = tester.widget<Text>(find.text('choice A'));
    expect(selectedLabel.style?.color, scheme.onPrimary);
  });

  testWidgets('sheet preserves repeated checkbox values, radio zero and text', (
    tester,
  ) async {
    final theme = field(
      'theme',
      'checkbox',
      required: true,
      choices: {'1': 'choice A', '4': 'choice B'},
    );
    final ai = field(
      'AI',
      'radio',
      required: true,
      choices: {'0': 'no AI', '2': 'generated'},
    );
    final tools = field('tools', 'textarea');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ThreadOptionsSheet(fields: [theme, ai, tools])),
      ),
    );
    for (final label in ['choice A', 'choice B', 'generated', 'no AI']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }
    await tester.enterText(find.byType(TextField), 'example tool');
    expect(theme.submissionValues, ['1', '4']);
    expect(ai.submissionValues, ['0']);
    expect(ai.error, isNull);
    expect(tools.submissionValues, ['example tool']);
  });
}
