// Strona WWW: Sonoffy i automatyzacje (README, „Strona WWW”):
// flutter build web --release -t lib/main_web.dart

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:wspolne/wspolne.dart';

import 'data/cloud_access.dart';
import 'data/cloud_store.dart';
import 'firebase_options.dart';
import 'web/web_app.dart';
import 'web/web_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (firebaseConfigured) await Firebase.initializeApp(options: firebaseOptions);
  runApp(HomeWebApp(account: firebaseConfigured ? _FirebaseAccount() : null));
}

class _FirebaseAccount implements WebAccount {
  @override
  Stream<String?> get user => FirebaseAuth.instance.authStateChanges().map((u) => u?.uid);

  @override
  CloudAccess access() => _WebCloudAccess();

  @override
  Future<void> signOut() => FirebaseAuth.instance.signOut();

  @override
  Widget login() => const LoginScreen(
    appName: 'HomeAutomation',
    icon: Icons.home_outlined,
    description: 'Sonoffy i automatyzacje Twojego domu.',
  );
}

class _WebCloudAccess extends FirebaseCloudAccess {
  _WebCloudAccess() : super(firebaseOptions);

  @override
  late final CloudStore store = WebPageStore(super.store);
}
