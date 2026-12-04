import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/core/types/money.dart';

void main() {
  group('PkrMoney', () {
    test('stores integer paisa and formats whole rupees', () {
      final fare = PkrMoney.fromWholeRupees(450);

      expect(fare.paisa, 45000);
      expect(fare.wholeRupees, 450);
      expect(fare.remainingPaisa, 0);
      expect(fare.formatDisplay(), 'PKR 450');
    });

    test('formats fractional paisa with zero-padded minor units', () {
      final fare = PkrMoney.fromPaisa(12505);

      expect(fare.wholeRupees, 125);
      expect(fare.remainingPaisa, 5);
      expect(fare.formatDisplay(), 'PKR 125.05');
    });

    test('adds two PkrMoney values accurately in integer paisa', () {
      final base = PkrMoney.fromPaisa(25050);
      final counterOffer = PkrMoney.fromPaisa(4950);

      expect((base + counterOffer).paisa, 30000);
      expect((base + counterOffer).formatDisplay(), 'PKR 300');
    });

    test('rejects negative paisa or rupees', () {
      expect(() => PkrMoney.fromPaisa(-1), throwsArgumentError);
      expect(() => PkrMoney.fromWholeRupees(-10), throwsArgumentError);
    });
  });
}
