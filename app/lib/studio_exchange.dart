part of 'main.dart';

extension _ExchangeInput on _ComposerState {
  String get rateCaption {
    if (owner.hidden) return '••••';
    if (_dealRate case final quote?) return quote.caption;
    if (received.isEmpty) return '按当前报价';
    final outgoing = units, incoming = parseUnits(received, places(into));
    if (outgoing == null || outgoing <= 0 || incoming == null) return '按实收';
    final ratio =
        incoming / outgoing * math.pow(10, places(this.unit) - places(into));
    return '1 ${this.unit} ≈ ${ratio.toStringAsPrecision(6)} $into';
  }

  Widget exchangeLine() {
    Widget field(
      String key,
      String label,
      String value,
      VoidCallback change, {
      int flex = 1,
      bool important = false,
    }) {
      return Expanded(
        flex: flex,
        child: Semantics(
          button: true,
          child: GestureDetector(
            key: Key('g-exchange-$key'),
            behavior: HitTestBehavior.opaque,
            onTap: change,
            child: SizedBox(
              height: 58,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 18,
                    child: fitText(
                      label,
                      type(12, color: context.secondary),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 21,
                    child: fitText(
                      value,
                      type(
                        15,
                        weight: strong,
                        color: important ? context.link : context.text,
                      ),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: context.surface,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        children: [
          field('price', '成交价', rateCaption, exchangePrice, flex: 5),
          const SizedBox(width: 10),
          field(
            'received',
            '实际到账',
            (units ?? 0) <= 0 && received.isEmpty ? '输入金额' : arrivedLabel,
            receiptValue,
            flex: 4,
            important: true,
          ),
          if (!plan || fee > 0) ...[
            const SizedBox(width: 8),
            field(
              'fee',
              '手续费',
              fee == 0 ? '添加' : owner.visibleCash(fee, this.unit),
              transferFee,
              flex: 3,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> exchangePrice() async {
    if (!exchange) return;
    final old = _dealRate, from = this.unit, to = into;
    final shown = units;
    final pair = (source, target);
    var reverse = old?.base == to;
    var value = owner.hidden ? '' : old?.value ?? '';
    var replacing = value.isNotEmpty;
    String? error;
    final result = await owner.panel<(DealRate?,)>('成交价', (ctx) {
      return StatefulBuilder(
        builder: (ctx, update) {
          final conceal = owner.hidden && replacing;
          final base = reverse ? to : from;
          final counter = reverse ? from : to;
          final quote = DealRate.parse(base, counter, value);
          final incoming = shown == null
              ? null
              : replacing && old != null
              ? arrival(shown)
              : quote?.convert(shown, from);
          void typeDigit(String digit) {
            owner.tick();
            update(() {
              error = null;
              if (conceal) value = '';
              if (digit == '⌫' || digit == 'clear') {
                value = digit == 'clear' || value.isEmpty
                    ? ''
                    : value.substring(0, value.length - 1);
              } else {
                if (replacing) value = '';
                if (digit == '.') {
                  if (!value.contains('.')) {
                    value = value.isEmpty ? '0.' : '$value.';
                  }
                } else if (value == '0') {
                  value = digit;
                } else if (value.contains('.')
                    ? value.split('.').last.length < 12
                    : value.length < 14) {
                  value += digit;
                } else {
                  error = '最多 14 位整数，12 位小数';
                }
              }
              replacing = false;
            });
          }

          void submit() {
            if (quote == null) {
              update(() => error = '请输入大于 0 的成交价');
            } else if (shown != null && shown > 0 && incoming == null) {
              update(() => error = '到账金额超出范围或不足最小单位');
            } else {
              Navigator.pop(ctx, (replacing && old != null ? old : quote,));
            }
          }

          final preview =
              error ??
              ((shown ?? 0) <= 0 || quote == null
                  ? '1 $base 可兑换多少 $counter'
                  : incoming == null
                  ? '请检查到账金额'
                  : '${owner.visibleCash(shown!, from)}  →  ${owner.visibleCash(incoming, to)}');
          return Column(
            children: [
              _Segments(
                ['$from → $to', '$to → $from'],
                reverse ? 1 : 0,
                (index) {
                  if (reverse == (index == 1)) return;
                  owner.tick();
                  update(() {
                    reverse = !reverse;
                    // An on-screen approximation is never used as a new rate.
                    value = !owner.hidden && old?.base == (reverse ? to : from)
                        ? old!.value
                        : '';
                    replacing = value.isNotEmpty;
                    error = null;
                  });
                },
                key: const Key('g-price-direction'),
                reduce: owner.reduce,
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 43,
                child: fitText(
                  '1 $base = ${conceal
                      ? "••••"
                      : value.isEmpty
                      ? "…"
                      : value} $counter',
                  type(25, weight: strong),
                ),
              ),
              SizedBox(
                height: 29,
                child: fitText(
                  preview,
                  type(14, color: error != null ? ctx.accent : ctx.secondary),
                ),
              ),
              const SizedBox(height: 9),
              for (final row in const ['123', '456', '789', '.0⌫'])
                SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      for (final digit in row.split(''))
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: _Keycap(
                              value: digit,
                              action: () => typeDigit(digit),
                              longPress: digit == '⌫'
                                  ? () => typeDigit('clear')
                                  : null,
                              primary: false,
                              reduce: owner.reduce,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 11),
              Row(
                children: [
                  Expanded(
                    child: _Button(
                      '按当前报价',
                      () => Navigator.pop(ctx, (null,)),
                      fill: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Button(
                      '应用',
                      submit,
                      primary: true,
                      fill: true,
                      key: const Key('g-price-apply'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      );
    });
    if (!mounted || result == null || pair != (source, target)) return;
    refresh(() {
      _dealRate = result.$1;
      if (old == null || !identical(_dealRate, old)) received = '';
      _fixedReceipt = false;
      _storedPair = _restoredAmount && amount.isNotEmpty;
    });
  }
}
