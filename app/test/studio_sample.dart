import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';

/// One source of truth for cases T02 and T03 in the product specification.
/// Dec 8–21 = 600. Dec 9–22 = 630. Six food purchases sum to 240.
LedgerBook sampleRangeBook() {
  final b = LedgerBook.blank()..accounts.add(Account('微信钱包', '微信钱包', 200000));
  const data = [
    (Kind.food, 45),
    (Kind.train, 20),
    (Kind.market, 95),
    (Kind.food, 35),
    (Kind.music, 60),
    (Kind.train, 30),
    (Kind.food, 40),
    (Kind.market, 85),
    (Kind.train, 20),
    (Kind.food, 50),
    (Kind.train, 20),
    (Kind.food, 25),
    (Kind.train, 30),
    (Kind.food, 45),
    (Kind.market, 75),
  ];
  const names = {Kind.train: '地铁', Kind.music: '电影', Kind.market: '小卖部'};
  for (final (i, (kind, yuan)) in data.indexed) {
    final title = names[kind] ?? (i.isEven ? '午餐' : '晚餐');
    b.add(Entry(i + 8 - 29, '12:20', title, yuan * 100, kind));
  }
  return b;
}

Future<void> useSample(WidgetTester t) async {
  final o = ownerOf(t);
  o.change(() {
    o.book = sampleRangeBook();
  });
  await t.pumpAndSettle();
}

dynamic atlas(WidgetTester t) => t.state(id('calendar-atlas'));

Offset dateCell(WidgetTester t, int day) {
  final dynamic lens = atlas(t);
  final Rect rect = lens.grid.cell(monthOf(day), day);
  return t.getTopLeft(id('g-lens')) + rect.center;
}

Future<TestGesture> dragDates(WidgetTester t, int from, int to) async {
  final g = await t.startGesture(dateCell(t, from));
  await t.pump(const Duration(milliseconds: 580));
  await g.moveTo(dateCell(t, to));
  await t.pump();
  return g;
}

Future<void> sendSample(WidgetTester t) async {
  await useSample(t);
  await go(t, 1);
  final g = await dragDates(t, 21 - 29, 8 - 29);
  await g.up();
  await t.pumpAndSettle();
  await hit(t, 'calendar-send');
}
