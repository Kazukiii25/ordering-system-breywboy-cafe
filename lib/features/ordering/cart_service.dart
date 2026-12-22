import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../core/formatters.dart';
import '../../models/cart_item.dart';
import '../../models/menu_item.dart';

typedef _JsonMap = Map<String, dynamic>;

bool _isPlaceholderName(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed.toLowerCase() == 'guest';
}

Map<String, String> _readParticipantsMap(_JsonMap? sessionData) {
  final Map<String, String> result = {};
  if (sessionData == null) return result;

  final raw = sessionData['participants'];
  if (raw is Map) {
    raw.forEach((k, v) {
      final uid = k.toString().trim();
      final name = v?.toString().trim() ?? '';
      if (uid.isNotEmpty && name.isNotEmpty) {
        result[uid] = name;
      }
    });
  }

  // Fallback for legacy flat keys "participants.<uid>"
  sessionData.forEach((k, v) {
    if (k.startsWith('participants.')) {
      final uid = k.substring('participants.'.length).trim();
      final name = v?.toString().trim() ?? '';
      if (uid.isNotEmpty && name.isNotEmpty) {
        final existing = result[uid] ?? '';
        if (existing.isEmpty ||
            (_isPlaceholderName(existing) && !_isPlaceholderName(name))) {
          result[uid] = name;
        }
      }
    }
  });

  return result;
}

String _resolveDinerName(
  Map<String, String> participants,
  String uid,
  String fallback,
) {
  final live = participants[uid]?.trim() ?? '';
  if (!_isPlaceholderName(live)) return live;
  final fb = fallback.trim();
  if (!_isPlaceholderName(fb)) return fb;
  if (live.isNotEmpty) return live;
  if (fb.isNotEmpty) return fb;
  return 'Guest';
}

String _pickBetterName(String preferred, String existing) {
  final p = preferred.trim();
  final e = existing.trim();
  if (!_isPlaceholderName(p)) return p;
  if (!_isPlaceholderName(e)) return e;
  if (p.isNotEmpty) return p;
  if (e.isNotEmpty) return e;
  return 'Guest';
}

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
    final sessionRef = _db.collection('tableSessions').doc(sessionId);
    final cartCol = sessionRef.collection('cartItems');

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
      // Reads first: pull live session participants so 'Guest' is never stored
      final sessionSnap = await tx.get(sessionRef);
      final snap = await tx.get(docRef);
      final participants = _readParticipantsMap(sessionSnap.data());
      final resolvedName =
          _resolveDinerName(participants, participantId, nickname);

      if (snap.exists) {
        final data = snap.data();
        final currentQty = (data?['quantity'] as num? ?? 1).toInt();
        final existingAddedByUid =
            data?['addedByUid']?.toString() ?? participantId;
        final existingAddedByName =
            data?['addedByNickname']?.toString() ?? '';
        final ownerFallback = existingAddedByUid == participantId
            ? resolvedName
            : existingAddedByName;
        final updatedAddedByName = _pickBetterName(
          _resolveDinerName(participants, existingAddedByUid, ownerFallback),
          existingAddedByName,
        );

        final rawSharedUids = data?['sharedWithUids'] as List?;
        final rawSharedNames = data?['sharedWithNames'] as List?;
        final List<String> updatedSharedUids =
            (rawSharedUids != null && rawSharedUids.isNotEmpty)
                ? rawSharedUids.map((e) => e.toString()).toList()
                : [existingAddedByUid];
        final List<String> updatedSharedNames = List<String>.generate(
          updatedSharedUids.length,
          (i) {
            final uid = updatedSharedUids[i];
            final existingName =
                (rawSharedNames != null && i < rawSharedNames.length)
                    ? rawSharedNames[i].toString()
                    : (uid == existingAddedByUid ? updatedAddedByName : '');
            return _resolveDinerName(participants, uid, existingName);
          },
        );

        tx.update(docRef, {
          'name': displayName,
          'unitPrice': selectedPrice,
          'temperature': cleanTemp,
          'addOns': cleanAddOns,
          'quantity': currentQty + 1,
          'addedByNickname': updatedAddedByName,
          'sharedWithUids': updatedSharedUids,
          'sharedWithNames': updatedSharedNames,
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
          addedByNickname: resolvedName,
          sharedWithUids: [participantId],
          sharedWithNames: [resolvedName],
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
    final sessionRef = _db.collection('tableSessions').doc(sessionId);
    final ref = sessionRef.collection('cartItems').doc(cartItemId);

    return _db.runTransaction((tx) async {
      final sessionSnap = await tx.get(sessionRef);
      final snap = await tx.get(ref);
      if (!snap.exists) return true;

      final participants = _readParticipantsMap(sessionSnap.data());
      final data = snap.data()!;

      final existingAddedByUid = data['addedByUid']?.toString() ?? '';
      final existingAddedByName = data['addedByNickname']?.toString() ?? '';
      final updatedAddedByName = _pickBetterName(
        _resolveDinerName(
          participants,
          existingAddedByUid,
          existingAddedByName,
        ),
        existingAddedByName,
      );

      final rawUids = data['sharedWithUids'] as List?;
      final rawNames = data['sharedWithNames'] as List?;
      final List<String> uids = (rawUids != null && rawUids.isNotEmpty)
          ? rawUids.map((e) => e.toString()).toList()
          : [existingAddedByUid];
      final List<String> names = List<String>.generate(
        uids.length,
        (i) {
          final fallback = (rawNames != null && i < rawNames.length)
              ? rawNames[i].toString()
              : (uids[i] == existingAddedByUid ? updatedAddedByName : '');
          return _resolveDinerName(participants, uids[i], fallback);
        },
      );

      final idx = uids.indexOf(targetUid);
      if (idx != -1) {
        if (uids.length <= 1) return false;
        uids.removeAt(idx);
        names.removeAt(idx);
      } else {
        uids.add(targetUid);
        names.add(_resolveDinerName(participants, targetUid, targetName));
      }

      tx.update(ref, {
        'addedByNickname': updatedAddedByName,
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
    final sessionRef = _db.collection('tableSessions').doc(sessionId);
    final cartCol = sessionRef.collection('cartItems');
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
    final Map<String, DocumentReference<_JsonMap>> pendingPayByUid = {};
    for (final doc in pendingSnap.docs) {
      final dUid = doc.data()['dinerUid']?.toString();
      if (dUid != null && dUid.isNotEmpty) {
        pendingPayByUid[dUid] = doc.reference;
      }
    }

    final orderRef = _db.collection('orders').doc();

    await _db.runTransaction((tx) async {
      // --- PHASE 1: ALL READS FIRST ---
      final sessionSnap = await tx.get(sessionRef);
      final participants = _readParticipantsMap(sessionSnap.data());

      final List<DocumentSnapshot<_JsonMap>> liveCartDocs = [];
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
      final Map<String, _JsonMap> menuDocs = {};
      for (final menuId in uniqueMenuIds) {
        final mSnap = await tx.get(_db.collection('menuItems').doc(menuId));
        if (mSnap.exists) menuDocs[menuId] = mSnap.data()!;
      }

      final Map<String, double> deductions = {};
      final List<_JsonMap> orderItems = [];
      final Map<String, _JsonMap> dinerBillAdditions = {};
      int orderTotalCents = 0;

      for (final doc in liveCartDocs) {
        final c = doc.data()!;
        final qty = (c['quantity'] as num).toInt();
        final unitPrice = (c['unitPrice'] as num).toDouble();
        final lineTotalCents = (unitPrice * 100).round() * qty;
        orderTotalCents += lineTotalCents;

        final addedByUid = c['addedByUid']?.toString() ?? '';
        final rawAddedByName = c['addedByNickname']?.toString() ?? 'Guest';
        final addedByName =
            _resolveDinerName(participants, addedByUid, rawAddedByName);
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
        final List<String> sharedNames = List<String>.generate(
          sharedUids.length,
          (i) {
            final sUid = sharedUids[i];
            final fallback =
                (rawSharedNames != null && i < rawSharedNames.length)
                    ? rawSharedNames[i].toString()
                    : (sUid == addedByUid ? addedByName : 'Guest');
            return _resolveDinerName(participants, sUid, fallback);
          },
        );

        final shareCentsList = splitCents(lineTotalCents, sharedUids.length);
        final List<_JsonMap> shareBreakdown = [];

        for (int i = 0; i < sharedUids.length; i++) {
          final sUid = sharedUids[i];
          final sName = sharedNames[i];
          final sCents = shareCentsList[i];
          final sAmount = sCents / 100.0;

          shareBreakdown.add({
            'uid': sUid,
            'nickname': sName,
            'shareAmount': sAmount,
          });

          final existingEntry = dinerBillAdditions[sUid];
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

          final prevNickname = existingEntry?['nickname']?.toString() ?? '';
          final mergedNickname = _pickBetterName(
            _resolveDinerName(participants, sUid, sName),
            prevNickname,
          );

          dinerBillAdditions[sUid] = {
            'nickname': mergedNickname,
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
          final prev = deductions[matId] ?? 0;
          deductions[matId] = prev + (perServing * qty);
        }
      }

      // Read raw material docs needed for stock deduction
      final Map<String, DocumentSnapshot<_JsonMap>> matSnaps = {};
      for (final matId in deductions.keys) {
        matSnaps[matId] =
            await tx.get(_db.collection('rawMaterials').doc(matId));
      }

      for (final entry in deductions.entries) {
        final snap = matSnaps[entry.key]!;
        if (!snap.exists) continue;
        final cur = (snap.data()!['currentStock'] as num).toDouble();
        final deduct = entry.value;
        if (cur - deduct < 0) {
          throw Exception(
            'Insufficient stock for ${snap.data()!['name']}. Ask staff to check availability.',
          );
        }
      }

      // Re-read any existing pending payment docs inside the transaction
      final Map<String, DocumentSnapshot<_JsonMap>> existingPaySnaps = {};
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
        final deduct = entry.value;
        final newStock = cur - deduct;
        tx.update(snap.reference, {
          'currentStock': newStock,
          'isLowStock': newStock <= thresh,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }

      // Directly create or append to each diner's checkout bill
      for (final entry in dinerBillAdditions.entries) {
        final dUid = entry.key;
        final billInfo = entry.value;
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
          final existingName = prevData?['dinerNickname']?.toString() ?? '';
          final finalNickname = _pickBetterName(
            _resolveDinerName(participants, dUid, nickname),
            existingName,
          );
          tx.update(existingSnap.reference, {
            'amount': (prevCents + addCents) / 100.0,
            'dinerNickname': finalNickname,
            'items': [...prevItems, ...newDetails],
          });
        } else {
          final payRef = _db.collection('payments').doc();
          tx.set(payRef, {
            'sessionId': sessionId,
            'tableId': tableId,
            'scope': 'individual',
            'dinerUid': dUid,
            'dinerNickname': _resolveDinerName(participants, dUid, nickname),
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