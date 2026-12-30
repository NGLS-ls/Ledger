import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

Finder id(String name) => find.byKey(Key(name));
dynamic ownerOf(WidgetTester t) => t.state(find.byType(Overview));
Future<void> bootStudio(
  WidgetTester t, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool night = false,
  Insets insets = const Insets(38, 16),
}) async {
  setBookDay(sampleDay);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.padding = FakeViewPadding(top: insets.top, bottom: insets.bottom);
  t.view.viewPadding = t.view.padding;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  t.platformDispatcher.platformBrightnessTestValue = night
      ? Brightness.dark
      : Brightness.light;
  addTearDown(() {
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
    setBookDay(sampleDay);
  });
  await t.pumpWidget(const Ledger(studio: true));
  await t.pumpAndSettle();
  expect(ownerOf(t).studio, isTrue);
}

class Insets {
  const Insets(this.top, this.bottom);
  final double top, bottom;
}

Future<void> hit(WidgetTester t, String key) async {
  await t.tap(id(key));
  await t.pumpAndSettle();
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

Future<void> go(WidgetTester t, int tab) => hit(t, 'tab-$tab');
