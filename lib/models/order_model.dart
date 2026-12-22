import 'package:cloud_firestore/cloud_firestore.dart';

class OrderItemShare {
  final String uid;
  final String nickname;
  final double shareAmount;

  OrderItemShare({
    required this.uid,
    required this.nickname,
    required this.shareAmount,
  });

  factory OrderItemShare.fromMap(Map<String, dynamic> map) => OrderItemShare(
        uid: map['uid']?.toString() ?? '',
        nickname: map['nickname']?.toString() ?? 'Guest',
        shareAmount: (map['shareAmount'] as num? ?? 0).toDouble(),
      );

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'nickname': nickname,
        'shareAmount': shareAmount,
      };
}

class OrderLineItem {
  final String menuItemId;
  final String name;
  final double unitPrice;
  final int quantity;
  final String temperature;
  final List<String> addOns;
  final String notes;
  final String dinerUid;
  final String dinerNickname;
  final List<String> sharedWithUids;
  final List<String> sharedWithNames;
  final List<OrderItemShare> shareBreakdown;

  OrderLineItem({
    required this.menuItemId,
    required this.name,
    required this.unitPrice,
    required this.quantity,
    this.temperature = '',
    this.addOns = const [],
    required this.notes,
    required this.dinerUid,
    required this.dinerNickname,
    required this.sharedWithUids,
    required this.sharedWithNames,
    required this.shareBreakdown,
  });

  double get subtotal => unitPrice * quantity;

  factory OrderLineItem.fromMap(Map<String, dynamic> map) {
    final unitPrice = (map['unitPrice'] as num? ?? 0).toDouble();
    final qty = (map['quantity'] as num? ?? 1).toInt();
    final dUid = map['dinerUid']?.toString() ?? '';
    final dName = map['dinerNickname']?.toString() ?? 'Guest';
    final rawAddOns = map['addOns'] as List?;
    final rawUids = map['sharedWithUids'] as List?;
    final rawNames = map['sharedWithNames'] as List?;
    final rawBreakdown = map['shareBreakdown'] as List?;

    final breakdown = (rawBreakdown != null && rawBreakdown.isNotEmpty)
        ? rawBreakdown
            .map((e) => OrderItemShare.fromMap(Map<String, dynamic>.from(e)))
            .toList()
        : [
            OrderItemShare(
              uid: dUid,
              nickname: dName,
              shareAmount: unitPrice * qty,
            ),
          ];

    return OrderLineItem(
      menuItemId: map['menuItemId']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      unitPrice: unitPrice,
      quantity: qty,
      temperature: map['temperature']?.toString() ?? '',
      addOns: rawAddOns != null
          ? rawAddOns.map((e) => e.toString()).toList()
          : const [],
      notes: map['notes']?.toString() ?? '',
      dinerUid: dUid,
      dinerNickname: dName,
      sharedWithUids: (rawUids != null && rawUids.isNotEmpty)
          ? rawUids.map((e) => e.toString()).toList()
          : [dUid],
      sharedWithNames: (rawNames != null && rawNames.isNotEmpty)
          ? rawNames.map((e) => e.toString()).toList()
          : [dName],
      shareBreakdown: breakdown,
    );
  }

  Map<String, dynamic> toMap() => {
        'menuItemId': menuItemId,
        'name': name,
        'unitPrice': unitPrice,
        'quantity': quantity,
        'temperature': temperature,
        'addOns': addOns,
        'notes': notes,
        'dinerUid': dinerUid,
        'dinerNickname': dinerNickname,
        'sharedWithUids': sharedWithUids,
        'sharedWithNames': sharedWithNames,
        'shareBreakdown': shareBreakdown.map((s) => s.toMap()).toList(),
      };
}

class OrderModel {
  final String id;
  final String sessionId;
  final String tableId;
  final String status;
  final double totalAmount;
  final DateTime submittedAt;
  final List<OrderLineItem> items;

  OrderModel({
    required this.id,
    required this.sessionId,
    required this.tableId,
    required this.status,
    required this.totalAmount,
    required this.submittedAt,
    required this.items,
  });

  factory OrderModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final rawItems = data['items'] as List? ?? [];
    final ts = data['submittedAt'] as Timestamp?;
    return OrderModel(
      id: doc.id,
      sessionId: data['sessionId']?.toString() ?? '',
      tableId: data['tableId']?.toString() ?? '',
      status: data['status']?.toString() ?? 'pending',
      totalAmount: (data['totalAmount'] as num? ?? 0).toDouble(),
      submittedAt: ts?.toDate() ?? DateTime.now(),
      items: rawItems
          .map((e) => OrderLineItem.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}