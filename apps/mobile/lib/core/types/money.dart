/// Integer minor-unit representation of Pakistani Rupees (PKR paisa).
///
/// 1 PKR = 100 paisa. Floating-point types must never be used for fares,
/// balances, or settlements.
class PkrMoney {
  const PkrMoney._(this.paisa);

  factory PkrMoney.fromPaisa(int paisa) {
    if (paisa < 0) {
      throw ArgumentError.value(
        paisa,
        'paisa',
        'Monetary amounts cannot be negative.',
      );
    }
    return PkrMoney._(paisa);
  }

  factory PkrMoney.fromWholeRupees(int rupees) {
    if (rupees < 0) {
      throw ArgumentError.value(
        rupees,
        'rupees',
        'Monetary amounts cannot be negative.',
      );
    }
    return PkrMoney._(rupees * 100);
  }

  final int paisa;

  int get wholeRupees => paisa ~/ 100;
  int get remainingPaisa => paisa % 100;

  PkrMoney operator +(PkrMoney other) => PkrMoney._(paisa + other.paisa);

  /// Formats integer paisa cleanly for UI display without floating-point math.
  String formatDisplay() {
    if (remainingPaisa == 0) {
      return 'PKR $wholeRupees';
    }
    final minor = remainingPaisa.toString().padLeft(2, '0');
    return 'PKR $wholeRupees.$minor';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PkrMoney &&
          runtimeType == other.runtimeType &&
          paisa == other.paisa;

  @override
  int get hashCode => paisa.hashCode;

  @override
  String toString() => 'PkrMoney($paisa paisa)';
}
