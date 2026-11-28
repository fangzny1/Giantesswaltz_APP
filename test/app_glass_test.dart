import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:giantesswaltz_app/app_glass.dart';
import 'package:giantesswaltz_app/offline_search_page.dart';
import 'package:giantesswaltz_app/settings_page.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'detail glass stays under status icons when the toolbar scrolls away',
    (tester) async {
      const inset = 40.0;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: inset);
      useLiquidGlass.value = true;
      addTearDown(() {
        tester.view.resetPadding();
        tester.view.resetDevicePixelRatio();
        useLiquidGlass.value = false;
      });
      await tester.pumpWidget(
        AppGlassScope(
          child: const MaterialApp(
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  ThreadGlassHeader(title: Text('thread title')),
                  SliverToBoxAdapter(child: SizedBox(height: 2400)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Rect header() => tester.getRect(
        find.byWidget(
          tester.widget<SliverAppBar>(find.byType(SliverAppBar)).flexibleSpace!,
        ),
      );
      expect(header().top, 0);
      expect(header().height, inset + kToolbarHeight);
      expect(
        tester.getTopLeft(find.text('thread title')).dy,
        greaterThanOrEqualTo(inset),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(header().top, 0);
      expect(header().height, inset);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(header().height, inset + kToolbarHeight);
    },
  );

  testWidgets(
    'settings toggles glass on existing routes without losing input',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final navigator = GlobalKey<NavigatorState>();
      addTearDown(() => useLiquidGlass.value = false);
      await tester.pumpWidget(
        AppGlassScope(
          child: MaterialApp(
            navigatorKey: navigator,
            home: const OfflineSearchPage(),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'saved query');
      expect(find.byType(LiquidGlass), findsNothing);

      for (final enabled in [true, false]) {
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '液态玻璃 (实验性)');
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(prefs.getBool('use_liquid_glass'), enabled);
        expect(
          find.byType(LiquidGlass),
          enabled ? findsOneWidget : findsNothing,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.byType(LiquidGlass),
          enabled ? findsOneWidget : findsNothing,
        );
        expect(find.text('saved query'), findsOneWidget);
      }
    },
  );
}
