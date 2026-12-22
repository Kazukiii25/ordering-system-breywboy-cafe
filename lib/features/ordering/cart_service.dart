import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../core/formatters.dart';
import '../../models/cart_item.dart';
import '../../models/menu_item.dart';

class CartService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  /// Splits totalCents equally across count people with zero rounding loss.
  static List<int> splitCents(int totalCents, int count) {
    if (count <= 0) return [totalCents];
    final base = totalCents ~/ count;
    final remainder = totalCents % count;
    return List<int>.generate(
      count,
      (i) => base + (i < remainder ? 1 : 0),
    );
  }

  Future<void> addOrIncrementItem({
    required String sessionId,
    required MenuItem item,
    required String participantId,
    required String nickname,
    String temperature = '',
    List<String> addOns = const [],
    String notes = '',
  }) async {
    final cartCol =
        _db.collection('tableSessions').doc(sessionId).collection('cartItems');

    final cleanTemp = temperature.trim().isEmpty
        ? ''
        : normalizeTemperatureLabel(temperature);

    final List<String> cleanAddOns = [];
    for (final raw in addOns) {
      final normalized = normalizeAddOnLabel(raw);
      if (normalized.isNotEmpty && !cleanAddOns.contains(normalized)) {
        cleanAddOns.add(normalized);
      }
    }
    cleanAddOns.sort((a, b) {
      final ia = kCoffeeAddOns.indexOf(a);
      final ib = kCoffeeAddOns.indexOf(b);
      if (ia != -1 && ib != -1) return ia.compareTo(ib);
      if (ia != -1) return -1;
      if (ib != -1) return 1;
      return a.compareTo(b);
    });

    final selectedPrice = item.totalUnitPrice(cleanTemp, cleanAddOns);
    final displayName = item.displayNameWithOptions(cleanTemp, cleanAddOns);

    final cleanNotes = notes.trim();
    final tempKey = cleanTemp.isEmpty ? 'std' : cleanTemp.toLowerCase();
    final addOnsKey = cleanAddOns.isEmpty
        ? 'base'
        : cleanAddOns
            .map((a) => a.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ''))
            .join('-');
    final notesKey = cleanNotes.isEmpty
        ? 'plain'
        : base64UrlEncode(utf8.encode(cleanNotes.toLowerCase()));
    final docId =
        '${participantId}_${item.id}_${tempKey}_${addOnsKey}_$notesKey';
    final docRef = cartCol.doc(docId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(docRef);
      if (snap.exists) {
        final data = snap.data();
        final currentQty = (data?['quantity'] as num? ?? 1).toInt();
        tx.update(docRef, {
          'name': displayName,
          'unitPrice': selectedPrice,
          'temperature': cleanTemp,
          'addOns': cleanAddOns,
          'quantity': currentQty + 1,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        final cartItem = CartItem(
          id: docId,
          menuItemId: item.id,
          name: displayName,
          unitPrice: selectedPrice,
          quantity: 1,
          temperature: cleanTemp,
          addOns: cleanAddOns,
          notes: cleanNotes,
          addedByUid: participantId,
          addedByNickname: nickname,
          sharedWithUids: [participantId],
          sharedWithNames: [nickname],
        );
        tx.set(docRef, cartItem.toFirestore());
      }
    });
  }

  Future<void> updateQuantity(
    String sessionId,
    String cartItemId,
    int newQty,
  ) async {
    final ref = _db
        .collection('tableSessions')
        .doc(sessionId)
        .collection('cartItems')
        .doc(cartItemId);
    if (newQty <= 0) {
      await ref.delete();
    } else {
      await ref.update({
        'quantity': newQty,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
  }

  /// Returns false if attempting to remove the last remaining diner.
  Future<bool> toggleSharedWith({
    required String sessionId,
    required String cartItemId,
    required String targetUid,
    required String targetName,
  }) async {
    final ref = _db
        .collection('tableSessions')
        .doc(sessionId)
        .collection('cartItems')
        .doc(cartItemId);

    return _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return true;
      final data = snap.data()!;

      final rawUids = data['sharedWithUids'] as List?;
      final rawNames = data['sharedWithNames'] as List?;
      final List<String> uids = (rawUids != null && rawUids.isNotEmpty)
          ? rawUids.map((e) => e.toString()).toList()
          : [data['addedByUid']?.toString() ?? ''];
      final List<String> names = (rawNames != null && rawNames.isNotEmpty)
          ? rawNames.map((e) => e.toString()).toList()
          : [data['addedByNickname']?.toString() ?? 'Guest'];

      final idx = uids.indexOf(targetUid);
      if (idx != -1) {
        if (uids.length <= 1) return false;
        uids.removeAt(idx);
        if (idx < names.length) names.removeAt(idx);
      } else {
        uids.add(targetUid);
        names.add(targetName);
      }

      tx.update(ref, {
        'sharedWithUids': uids,
        'sharedWithNames': names,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  /// Atomically submits the shared cart to kitchen, deducts raw stock,
  /// and sends each diner's exact share + order details straight to Checkouts.
  Future<String> submitGroupOrder({
    required String tableId,
    required String sessionId,
  }) async {
    final cartCol =
        _db.collection('tableSessions').doc(sessionId).collection('cartItems');
    final initialSnap = await cartCol.get();
    if (initialSnap.docs.isEmpty) {
      throw Exception('Your cart is empty. Add at least one item first.');
    }

    // Look up existing pending individual bills for this session so Round 2+ merges cleanly
    final pendingSnap = await _db
        .collection('payments')
        .where('sessionId', isEqualTo: sessionId)
        .where('status', isEqualTo: 'pending')
        .where('scope', isEqualTo: 'individual')
        .get();
    final Map pendingPayByUid = {};
    for (final doc in pendingSnap.docs) {
      final dUid = doc.data()['dinerUid']?.toString();
      if (dUid != null && dUid.isNotEmpty) {
        pendingPayByUid[dUid] = doc.reference;
      }
    }

    final orderRef = _db.collection('orders').doc();

    await _db.runTransaction((tx) async {
      // --- PHASE 1: ALL READS FIRST ---
      final List liveCartDocs = [];
      for (final d in initialSnap.docs) {
        final fresh = await tx.get(d.reference);
        if (fresh.exists) liveCartDocs.add(fresh);
      }
      if (liveCartDocs.isEmpty) {
        throw Exception('This cart was already submitted.');
      }

      final uniqueMenuIds = liveCartDocs
          .map((d) => d.data()!['menuItemId'].toString())
          .toSet();
      final Map menuDocs = {};
      for (final menuId in uniqueMenuIds) {
        final mSnap =
            await tx.get(_db.collection('menuItems').doc(menuId.toString()));
        if (mSnap.exists) menuDocs[menuId] = mSnap.data()!;
      }

      final Map deductions = {};
      final List orderItems = [];
      final Map dinerBillAdditions = {};
      int orderTotalCents = 0;

      for (final doc in liveCartDocs) {
        final c = doc.data()!;
        final qty = (c['quantity'] as num).toInt();
        final unitPrice = (c['unitPrice'] as num).toDouble();
        final lineTotalCents = (unitPrice * 100).round() * qty;
        orderTotalCents += lineTotalCents;

        final addedByUid = c['addedByUid']?.toString() ?? '';
        final addedByName = c['addedByNickname']?.toString() ?? 'Guest';
        final temp = c['temperature']?.toString() ?? '';
        final rawAddOns = c['addOns'] as List?;
        final List<String> itemAddOns = rawAddOns != null
            ? rawAddOns.map((e) => e.toString()).toList()
            : <String>[];
        final rawSharedUids = c['sharedWithUids'] as List?;
        final rawSharedNames = c['sharedWithNames'] as List?;

        final List<String> sharedUids =
            (rawSharedUids != null && rawSharedUids.isNotEmpty)
                ? rawSharedUids.map((e) => e.toString()).toList()
                : [addedByUid];
        final List<String> sharedNames =
            (rawSharedNames != null && rawSharedNames.isNotEmpty)
                ? rawSharedNames.map((e) => e.toString()).toList()
                : [addedByName];

        final shareCentsList = splitCents(lineTotalCents, sharedUids.length);
        final List shareBreakdown = [];

        for (int i = 0; i < sharedUids.length; i++) {
          final sUid = sharedUids[i];
          final sName = i < sharedNames.length ? sharedNames[i] : 'Guest';
          final sCents = shareCentsList[i];
          final sAmount = sCents / 100.0;

          shareBreakdown.add({
            'uid': sUid,
            'nickname': sName,
            'shareAmount': sAmount,
          });

          final existingEntry = dinerBillAdditions[sUid] as Map?;
          final List itemDetails = existingEntry != null
              ? List.from(existingEntry['items'] as List)
              : [];
          itemDetails.add({
            'orderId': orderRef.id,
            'menuItemName': c['name'],
            'quantity': qty,
            'unitPrice': unitPrice,
            'lineTotal': lineTotalCents / 100.0,
            'shareAmount': sAmount,
            'temperature': temp,
            'addOns': itemAddOns,
            'notes': c['notes'] ?? '',
            'addedByNickname': addedByName,
            'sharedWithNames': sharedNames,
          });

          dinerBillAdditions[sUid] = {
            'nickname': sName,
            'addCents': ((existingEntry?['addCents'] as int?) ?? 0) + sCents,
            'items': itemDetails,
          };
        }

        orderItems.add({
          'menuItemId': c['menuItemId'],
          'name': c['name'],
          'unitPrice': unitPrice,
          'quantity': qty,
          'temperature': temp,
          'addOns': itemAddOns,
          'notes': c['notes'] ?? '',
          'dinerUid': addedByUid,
          'dinerNickname': addedByName,
          'sharedWithUids': sharedUids,
          'sharedWithNames': sharedNames,
          'shareBreakdown': shareBreakdown,
        });

        final menuData = menuDocs[c['menuItemId']?.toString()];
        final recipe = (menuData?['recipe'] as List?) ?? [];
        for (final r in recipe) {
          final matId = r['rawMaterialId'].toString();
          final perServing = (r['qtyPerServing'] as num).toDouble();
          final prev = (deductions[matId] as num? ?? 0).toDouble();
          deductions[matId] = prev + (perServing * qty);
        }
      }

      // Read raw material docs needed for stock deduction
      final Map matSnaps = {};
      for (final matId in deductions.keys) {
        matSnaps[matId] =
            await tx.get(_db.collection('rawMaterials').doc(matId.toString()));
      }

      for (final entry in deductions.entries) {
        final snap = matSnaps[entry.key]!;
        if (!snap.exists) continue;
        final cur = (snap.data()!['currentStock'] as num).toDouble();
        final deduct = (entry.value as num).toDouble();
        if (cur - deduct < 0) {
          throw Exception(
            'Insufficient stock for ${snap.data()!['name']}. Ask staff to check availability.',
          );
        }
      }

      // Re-read any existing pending payment docs inside the transaction
      final Map existingPaySnaps = {};
      for (final dUid in dinerBillAdditions.keys) {
        final ref = pendingPayByUid[dUid];
        if (ref != null) {
          existingPaySnaps[dUid] = await tx.get(ref);
        }
      }

      // --- PHASE 2: ALL WRITES ---
      tx.set(orderRef, {
        'sessionId': sessionId,
        'tableId': tableId,
        'status': 'pending',
        'totalAmount': orderTotalCents / 100.0,
        'submittedAt': FieldValue.serverTimestamp(),
        'items': orderItems,
      });

      for (final entry in deductions.entries) {
        final snap = matSnaps[entry.key]!;
        if (!snap.exists) continue;
        final cur = (snap.data()!['currentStock'] as num).toDouble();
        final thresh = (snap.data()!['lowStockThreshold'] as num).toDouble();
        final deduct = (entry.value as num).toDouble();
        final newStock = cur - deduct;
        tx.update(snap.reference, {
          'currentStock': newStock,
          'isLowStock': newStock <= thresh,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }

      // Directly create or append to each diner's checkout bill
      for (final entry in dinerBillAdditions.entries) {
        final dUid = entry.key.toString();
        final billInfo = entry.value as Map;
        final nickname = billInfo['nickname'].toString();
        final addCents = billInfo['addCents'] as int;
        final newDetails = List.from(billInfo['items'] as List);

        final existingSnap = existingPaySnaps[dUid];
        if (existingSnap != null &&
            existingSnap.exists &&
            existingSnap.data()?['status'] == 'pending') {
          final prevData = existingSnap.data();
          final prevCents =
              (((prevData?['amount'] as num?) ?? 0) * 100).round();
          final prevItems = List.from((prevData?['items'] as List?) ?? []);
          tx.update(existingSnap.reference, {
            'amount': (prevCents + addCents) / 100.0,
            'dinerNickname': nickname,
            'items': [...prevItems, ...newDetails],
          });
        } else {
          final payRef = _db.collection('payments').doc();
          tx.set(payRef, {
            'sessionId': sessionId,
            'tableId': tableId,
            'scope': 'individual',
            'dinerUid': dUid,
            'dinerNickname': nickname,
            'amount': addCents / 100.0,
            'status': 'pending',
            'referenceCode': generateBillRef(tableId),
            'items': newDetails,
            'createdAt': FieldValue.serverTimestamp(),
            'verifiedByUid': null,
            'paidAt': null,
          });
        }
      }

      for (final doc in liveCartDocs) {
        tx.delete(doc.reference);
      }
    });

    return orderRef.id;
  }
}