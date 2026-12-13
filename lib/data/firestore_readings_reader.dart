import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';

/// Reads a single `readings/<dateIso>` document from Firestore with a bounded
/// timeout, returning `null` when Firebase is not initialized or the document
/// does not exist.
typedef FirestoreReadingReader = Future<Map<String, dynamic>?> Function(String dateIso);

/// Default [FirestoreReadingReader] backed by `FirebaseFirestore.instance`.
Future<Map<String, dynamic>?> readFirestoreReadingDoc(
  String dateIso, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (Firebase.apps.isEmpty) return null;
  final snap = await FirebaseFirestore.instance.collection('readings').doc(dateIso).get().timeout(timeout);
  return snap.exists ? snap.data() : null;
}
