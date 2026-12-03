import 'package:cloud_firestore/cloud_firestore.dart';

import 'magazyn_miejsc.dart';
import 'miejsce.dart';

/// Moje miejsca na koncie: kolekcja `miejsca/{id}` w Firestore (reguły: App_storage/firebase/firestore.rules).
///
/// Dokument ma `ownerId`, `members` i `memberEmails` jak trasy (`TrasyWChmurze`), więc później
/// można miejsce udostępnić znajomym. Nie czekamy na serwer: bez internetu zapis czeka w kolejce
/// Firestore (w telefonie także po zamknięciu aplikacji).
class MiejscaWChmurze implements ChmuraMiejsc {
  MiejscaWChmurze(this.uid, this.email, {FirebaseFirestore? db}) : _db = db ?? FirebaseFirestore.instance;

  final String uid;
  final String email;
  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _miejsca => _db.collection('miejsca');

  @override
  Stream<(List<Miejsce>, bool)> obserwuj() => _miejsca
      .where('members', arrayContains: uid)
      .snapshots(includeMetadataChanges: true)
      .map((s) => ([for (final d in s.docs) Miejsce.zMapy(d.id, d.data())], !s.metadata.isFromCache));

  @override
  Future<void> utworz(Miejsce m) => _miejsca.doc(m.id).set({
    ...m.doMapy(),
    'ownerId': uid,
    'members': [uid],
    'memberEmails': {uid: email},
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  });

  @override
  Future<void> zmien(Miejsce m) =>
      _miejsca.doc(m.id).update({...m.doMapy(), 'updatedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> usun(String id) => _miejsca.doc(id).delete();
}
