import 'package:cloud_firestore/cloud_firestore.dart';

class CartItem {
  final String id;
  final String menuItemId;
  final String name;
  final double unitPrice;
  final int quantity;
  final String temperature;
  final List<String> addOns;
  final String notes;
  final String addedByUid;
  final String addedByNickname;
  final List<String> sharedWithUids;
  final List<String> sharedWithNames;

  CartItem({
    required this.id,
    required this.menuItemId,
    required this.name,
    required this.unitPrice,
    required this.quantity,
    this.temperature = '',
    this.addOns = const [],
    required this.notes,
    required this.addedByUid,
    required this.addedByNickname,
    required this.sharedWithUids,
    required this.sharedWithNames,
  });

  double get subtotal => unitPrice * quantity;

  double get sharePerPerson =>
      sharedWithUids.isEmpty ? subtotal : subtotal / sharedWithUids.length;

  factory CartItem.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final addedUid = data['addedByUid']?.toString() ?? '';
    final addedName = data['addedByNickname']?.toString() ?? 'Guest';
    final rawAddOns = data['addOns'] as List?;
    final rawUids = data['sharedWithUids'] as List?;
    final rawNames = data['sharedWithNames'] as List?;

    return CartItem(
      id: doc.id,
      menuItemId: data['menuItemId']?.toString() ?? '',
      name: data['name']?.toString() ?? '',
      unitPrice: (data['unitPrice'] as num? ?? 0).toDouble(),
      quantity: (data['quantity'] as num? ?? 1).toInt(),
      temperature: data['temperature']?.toString() ?? '',
      addOns: rawAddOns != null
          ? rawAddOns.map((e) => e.toString()).toList()
          : const [],
      notes: data['notes']?.toString() ?? '',
      addedByUid: addedUid,
      addedByNickname: addedName,
      sharedWithUids: (rawUids != null && rawUids.isNotEmpty)
          ? rawUids.map((e) => e.toString()).toList()
          : [addedUid],
      sharedWithNames: (rawNames != null && rawNames.isNotEmpty)
          ? rawNames.map((e) => e.toString()).toList()
          : [addedName],
    );
  }

  Map<String, dynamic> toFirestore() => {
        'menuItemId': menuItemId,
        'name': name,
        'unitPrice': unitPrice,
        'quantity': quantity,
        'temperature': temperature,
        'addOns': addOns,
        'notes': notes,
        'addedByUid': addedByUid,
        'addedByNickname': addedByNickname,
        'sharedWithUids': sharedWithUids,
        'sharedWithNames': sharedWithNames,
        'updatedAt': FieldValue.serverTimestamp(),
      };
}