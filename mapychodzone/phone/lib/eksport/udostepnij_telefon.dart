import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Zapisuje plik w katalogu tymczasowym i otwiera okno „Udostępnij”.
Future<void> udostepnijPlik({
  required String nazwaPliku,
  required String tresc,
  required String typ,
  String? tekst,
}) async {
  final katalog = await getTemporaryDirectory();
  final plik = File('${katalog.path}/$nazwaPliku');
  await plik.writeAsString(tresc);
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(plik.path, mimeType: typ)],
      text: tekst,
    ),
  );
}
