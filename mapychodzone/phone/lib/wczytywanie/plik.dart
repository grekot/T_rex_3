/// Wybór pliku do wczytania (np. GPX): w telefonie systemowe okno wyboru pliku i pliki otwarte
/// z innej aplikacji („Otwórz za pomocą”, „Udostępnij”), w przeglądarce `<input type=file>`.
library;

export 'plik_telefon.dart' if (dart.library.js_interop) 'plik_www.dart';
