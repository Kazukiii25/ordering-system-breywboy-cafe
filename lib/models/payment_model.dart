import 'package:cloud_firestore/cloud_firestore.dart';

class PaymentOrderDetail {
  final String orderId;
  final String menuItemName;
  final int quantity;
  final double unitPrice;
  final double lineTotal;
  final double shareAmount;
  final String notes;
  final String addedByNickname;
  final List<String> sharedWithNames;

  PaymentOrderDetail({
    required this.orderId,
    required this.menuItemName,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
    required this.shareAmount,
    required this.notes,
    required this.addedByNickname,
    required this.sharedWithNames,
  });

  bool get isShared => sharedWithNames.length > 1;

  factory PaymentOrderDetail.fromMap(Map<String, dynamic> map) {
    final rawNames = map['sharedWithNames'] as List? ?? [];
    return PaymentOrderDetail(
      orderId: map['orderId']?.toString() ?? '',
      menuItemName: map['menuItemName']?.toString() ?? '',
      quantity: (map['quantity'] as num? ?? 1).toInt(),
      unitPrice: (map['unitPrice'] as num? ?? 0).toDouble(),
      lineTotal: (map['lineTotal'] as num? ?? 0).toDouble(),
      shareAmount: (map['shareAmount'] as num? ?? 0).toDouble(),
      notes: map['notes']?.toString() ?? '',
      addedByNickname: map['addedByNickname']?.toString() ?? 'Guest',
      sharedWithNames: rawNames.map((e) => e.toString()).toList(),
    );
  }

  Map<String, dynamic> toMap() => {
        'orderId': orderId,
        'menuItemName': menuItemName,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'lineTotal': lineTotal,
        'shareAmount': shareAmount,
        'notes': notes,
        'addedByNickname': addedByNickname,
        'sharedWithNames': sharedWithNames,
      };
}

class PaymentModel {
  final String id;
  final String sessionId;
  final String tableId;
  final String scope;
  final String? dinerUid;
  final String dinerNickname;
  final double amount;
  final String status;
  final String referenceCode;
  final List<PaymentOrderDetail> items;
  final DateTime createdAt;
  final DateTime? paidAt;

  PaymentModel({
    required this.id,
    required this.sessionId,
    required this.tableId,
    required this.scope,
    this.dinerUid,
    required this.dinerNickname,
    required this.amount,
    required this.status,
    required this.referenceCode,
    required this.items,
    required this.createdAt,
    this.paidAt,
  });

  factory PaymentModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final rawItems = data['items'] as List? ?? [];
    return PaymentModel(
      id: doc.id,
      sessionId: data['sessionId']?.toString() ?? '',
      tableId: data['tableId']?.toString() ?? '',
      scope: data['scope']?.toString() ?? 'individual',
      dinerUid: data['dinerUid']?.toString(),
      dinerNickname: data['dinerNickname']?.toString() ?? 'Full Table',
      amount: (data['amount'] as num? ?? 0).toDouble(),
      status: data['status']?.toString() ?? 'pending',
      referenceCode: data['referenceCode']?.toString() ?? '',
      items: rawItems
          .map((e) => PaymentOrderDetail.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      createdAt: (data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      paidAt: (data['paidAt'] as Timestamp?)?.toDate(),
    );
  }
}