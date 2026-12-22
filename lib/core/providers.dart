import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_user.dart';
import '../models/cart_item.dart';
import '../models/menu_item.dart';
import '../models/order_model.dart';
import '../models/raw_material.dart';
import '../models/payment_model.dart';

final firestoreProvider = Provider((ref) => FirebaseFirestore.instance);

final authStateProvider = StreamProvider<User?>((ref) {
  return FirebaseAuth.instance.authStateChanges();
});

// Returns Staff/Admin profile, or null for guests / logged-out users
final appUserProvider = StreamProvider<AppUser?>((ref) {
  final user = ref.watch(authStateProvider).asData?.value;
  if (user == null || user.isAnonymous) return Stream.value(null);
  return ref
      .watch(firestoreProvider)
      .collection('users')
      .doc(user.uid)
      .snapshots()
      .map((doc) => doc.exists ? AppUser.fromFirestore(doc) : null);
});

final menuItemsProvider = StreamProvider<List<MenuItem>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('menuItems')
      .orderBy('category')
      .snapshots()
      .map((snap) => snap.docs.map(MenuItem.fromFirestore).toList());
});

final rawMaterialsProvider = StreamProvider<List<RawMaterial>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('rawMaterials')
      .orderBy('name')
      .snapshots()
      .map((snap) => snap.docs.map(RawMaterial.fromFirestore).toList());
});

final cartItemsProvider =
    StreamProvider.family<List<CartItem>, String>((ref, sessionId) {
  return ref
      .watch(firestoreProvider)
      .collection('tableSessions')
      .doc(sessionId)
      .collection('cartItems')
      .orderBy('updatedAt')
      .snapshots()
      .map((snap) => snap.docs.map(CartItem.fromFirestore).toList());
});

final sessionOrdersProvider =
    StreamProvider.family<List<OrderModel>, String>((ref, sessionId) {
  return ref
      .watch(firestoreProvider)
      .collection('orders')
      .where('sessionId', isEqualTo: sessionId)
      .snapshots()
      .map((snap) {
    final orders = snap.docs.map(OrderModel.fromFirestore).toList();
    orders.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
    return orders;
  });
});

typedef ParticipantMap = Map<String, String>;

final sessionParticipantsProvider =
    StreamProvider.family<ParticipantMap, String>((ref, sessionId) {
  return ref
      .watch(firestoreProvider)
      .collection('tableSessions')
      .doc(sessionId)
      .snapshots()
      .map((doc) {
    final data = doc.data();
    final ParticipantMap result = {};
    if (data == null) return result;

    final raw = data['participants'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final name = v?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          result[k.toString()] = name;
        }
      });
    }

    // Fallback in case an older document stored literal "participants.<uid>" keys
    data.forEach((k, v) {
      if (k.startsWith('participants.')) {
        final uid = k.substring('participants.'.length);
        final name = v?.toString().trim() ?? '';
        if (uid.isNotEmpty && name.isNotEmpty) {
          result.putIfAbsent(uid, () => name);
        }
      }
    });

    return result;
  });
});

final sessionPaymentsProvider =
    StreamProvider.family<List<PaymentModel>, String>((ref, sessionId) {
  return ref
      .watch(firestoreProvider)
      .collection('payments')
      .where('sessionId', isEqualTo: sessionId)
      .snapshots()
      .map((snap) {
    final payments = snap.docs.map(PaymentModel.fromFirestore).toList();
    payments.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return payments;
  });
});