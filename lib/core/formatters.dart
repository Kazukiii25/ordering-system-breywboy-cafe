import 'dart:math';

String formatRM(double amount) => 'RM ${amount.toStringAsFixed(2)}';

String generateBillRef(String tableId) {
  final rand = Random().nextInt(9000) + 1000;
  return 'BW-$tableId-$rand';
}