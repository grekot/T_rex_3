# MapyChodzone

Piesza mapa turystyczna **offline** na Androida (nazwa to gra słów: mapy piesze, do chodzenia).
Plan i decyzje: `C:\TMP\My_GIT\MapyChodzone\plan_aplikacji.md` (poza repozytorium).

Stan: **0.0.34** (27.12.2026): podgląd „Tras z parkingów” na mapie przed wyborem: dotknięcie trasy
na liście albo „Pokaż parkingi na mapie” pokazuje wszystkie parkingi (P), dotknięcie P rysuje trasę
z kartą (długość, czas, podejścia, zejścia, nachylenie, wersje) i „Wybierz trasę”; X chowa trasę,
„Lista tras” wraca do listy bez liczenia od nowa, „Zakończ podgląd” przywraca wcześniejszy plan
(`lib/ui/ekran_mapy_podglad.dart`).
0.0.33 (20.12.2026): „Trasy z parkingów” w jedną stronę, tam i z powrotem (domyślnie)
albo jako pętla: zejście do tego samego parkingu inną drogą (BRouter z omijaniem drogi wejścia,
zejście pokrywające się z wejściem w ponad 50 % odpada); w mapie pętla ma szczyt jako przystanek
i punkt „przez” na zejściu.
0.0.32 (20.12.2026): „Trasy z parkingów” na karcie szczytu: do 4 najbliższych parkingów
przy początku szlaku (ranga 3, do 12 km), z każdego 3 trasy BRouterem (Najkrócej, Szlakami, bez stromych),
lista w trzech wersjach: najkrótsza, najszybsza (czas DIN) i z najłagodniejszymi podejściami (najmniejsze
nachylenie na 100 m, najwyżej 2× dłuższa od najkrótszej); wybrana trasa trafia do panelu trasy
(`lib/trasa/trasy_na_szczyt.dart`). Chwilowy błąd brouter.de (400 przy wielu zapytaniach) ponawiany raz.
0.0.31 (7.12.2026): szlaki rowerowe (relacje OSM `route=bicycle` i `route=mtb`; warstwa
`rowery` w kafelkach szlaków regionów od poprawki wydania danych 7.12.2026) jako różowy pas pod pieszymi
(MTB przerywany) z numerami, włączane przełącznikiem „Szlaki rowerowe” w menu (domyślnie wyłączone,
zapamiętywane). Tryb trasy „Rowerem”: profil BRoutera `trekking` (telefon offline, strona brouter.de),
ze szlakami rowerowymi albo bez nich (ikona roweru w panelu), czas 15 km/h + 1 h na 500 m podjazdów,
bez punktów GOT. Po starcie komunikat, gdy pobrany region ma nowszą wersję na serwerze („Zaktualizuj”
otwiera Regiony map; w menu „Do aktualizacji: …”).
0.0.30 (4.12.2026): karta parkingu po dotknięciu znaczka P (opłata, liczba miejsc, nawierzchnia,
godziny i najdłuższy postój z OSM przez Overpass, od razu to, co wiedzą dane regionu; „Dojazd (Google Maps)”
i „Dodaj do trasy”). Parkingi bez nazwy wczytywane jako „Parking”. Telefon przy starcie sam pobiera
zmienione punkty i przeszkody pobranych regionów (poprawka wydania danych, np. parkingi 2.12.2026),
jak styl; wcześniej „P” nie było do ręcznej aktualizacji regionu. Po odświeżeniu stylu zapisany katalog
dostaje nowy rozmiar i sumę: bez tego bez internetu żaden region nie był gotowy i zamiast mapy
otwierała się lista regionów (naprawa także dla stylu odświeżonego przez 0.0.27–0.0.29).
0.0.29 (4.12.2026): szczegółowy widok wsi i miast przy dużym powiększeniu (jak na Mapy.com):
własne ikony w sprite'cie mapy (`tool/ikony_mapy.py`, oryginał Protomaps w `tool/sprite-protomaps`):
kościół, cmentarz, kapliczka, krzyż przydrożny, nocleg, apteka i wzór krzyżyków na cmentarze. Używa ich
styl z wydania danych (warstwy `pois_miejscowe`, `cmentarze_wzor`; do tego beżowa zabudowa, budynki
z obrysem, numery domów od z17, przystanki od z16). Dane bez zmian: budynki i adresy już są w paczkach.
0.0.28 (3.12.2026): Moje miejsca (parking, nocleg, źródło…): „Zapisz miejsce” w menu mapy,
znaczki na mapie, lista w menu, pierwsze w wyszukiwarce; zapis lokalny, po zalogowaniu scalanie
z Firestore `miejsca/{id}`. Wczytywanie trasy z pliku GPX (menu „Wczytaj GPX” i „Otwórz za pomocą”
z innych aplikacji; ślad bez przeliczania BRouterem, punkty wpt przy trasie jako przystanki).
Wyszukiwarka znajduje też miejscowości z indeksu Europy (miasta, wsie, przysiółki; miasta przed
szczytami, wsie po nich; nazwy w cyrylicy i greką przez name:en). Punkty GOT PTTK dla trasy
i wędrówki (regulamin od 1.01.2026, góry Polski, Czech i Słowacji). Pogoda na trasie z open-meteo
(dzień i godzina wyjścia, prognoza dla przystanków w godzinie dojścia, ostrzeżenia o burzy, wietrze
i zmroku). Karta miejsca także dla schronisk, chatek, przełęczy i wież: link do Wikipedii i Commons,
w schronisku strona www, telefon i noclegi z OSM (Overpass, zapasowo Wikidata).
0.0.27 (3.12.2026): wyszukiwarka znajduje szczyty, przełęcze, schroniska, chatki i wieże
widokowe w całej Europie, nie tylko w regionach (np. „Slemenova špica”): indeks ok. 400 tys. nazw
(`punkty-europa.tsv.gz`, 6,7 MB w R2, pole `punktyEuropa` w katalogu) telefon pobiera przy pierwszym
wyszukiwaniu i zapisuje; dalej szuka bez internetu. Europa od 3 liter, po regionach i po chwili bez
pisania. Litery bez akcentów także słoweńskie, chorwackie, francuskie, włoskie, skandynawskie.
Nazwy szczytów z mapy bazowej w całej Europie także ze starszym stylem w telefonie; telefon pobiera
nowszy styl, gdy zmienił się w tym samym wydaniu danych; karta szczytu także dla szczytów spoza regionów.
0.0.26 (2.12.2026): szlaki poza regionami i na ich granicach z jednego pliku całej Europy
(`szlaki-europa.pmtiles`, ok. 0,9 GB w R2, czytany kawałkami; pole `szlakiEuropa` w katalogu) w naszym
stylu zamiast obrazków Waymarked Trails (grube pasy i tabliczki). Kafelek w całości w regionie – szlaki
regionu jak dotąd; bez sieci szlaki pobranych regionów. Starszy katalog: dalej Waymarked Trails.
Kliknięcie szczytu otwiera kartę z wstępem z Wikipedii i zdjęciami z Wikimedia Commons; w menu mapy
„Pokaż w Google Maps” (pinezka w miejscu kliknięcia).
0.0.25 (2.12.2026): wyraźne granice państw (fioletowa przerywana linia na jasnej wstędze;
w stylu bazowym Protomaps szara linia ~1 px ginęła pod lasem i cieniowaniem). Aplikacja poprawia styl
sama (`wyrazneGranice` w `mozaika.dart`), bo styl jest w wydaniu danych; `narzedzia/styl.mjs` w repozytorium
danych robi to samo od następnego wydania. Parkingi przy szlakach (niebieskie „P”; dane w punktach
regionów od poprawki wydania danych 2.12.2026): przy początku lub końcu szlaku od z12, inne od z14,
w wyszukiwarce jako „Parking”.
0.0.24 (2.12.2026): w telefonie nie znikają kawałki mapy z nazwami w cyrylicy (granica
z Ukrainą, łemkowskie nazwy w Beskidzie Niskim): aplikacja miała glify tylko łacinki, a MapLibre Native
brak pliku zakresu glifów (`file://`) traktuje jako błąd i kafelka z taką nazwą nie rysuje wcale – stąd
z daleka pusty pas z7 x=71 i biała mapa w trybie samolotowym. Glify idą teraz przez serwer kafelków
(brak zakresu = pusta odpowiedź 204, napis bez tych znaków), a w aplikacji są też greka i cyrylica.
Znalezione na telefonie przez adb (zapytania do serwera kafelków i logcat: `Failed to load glyph range`).
0.0.23 (2.12.2026): wymuszony tryb online mapy (`forceOnlineMode`) – nie naprawiło białej mapy bez sieci
(przyczyną były glify, 0.0.24), zostaje, bo bez sieci MapLibre może nie pytać serwera w telefonie.
0.0.22 (1.12.2026): telefon nie gubi kawałków mapy przy słabej sieci: serwer kafelków po
błędzie sieci odpowiada 503 (MapLibre ponawia), a 204 („pusto”, które MapLibre pamięta) tylko wtedy, gdy
kafelka naprawdę nie ma; dawniej jeden błąd dawał na 20 s puste kafelki i z daleka znikały całe pasy mapy.
Mapa wzdłuż trasy nie zapisuje pustego kafelka po błędzie Workera. Testy serwera kafelków z siecią z błędami.
0.0.21 (1.12.2026): szlaki Waymarked Trails tylko na kafelkach, które w ogóle nie
dotykają regionu, i od z10 (w 0.0.20 zgrubne kafelki z9–z10 zahaczające o region MapLibre rozciągał
w regionie w grube, rozmyte pasy i białe prostokąty).
0.0.20 (1.12.2026): tryb online na całym świecie poza regionami (z internetem i po
zalogowaniu): mapa bazowa do z15 z API Protomaps przez Workera (on trzyma klucz; trasa `/protomaps/…`),
szlaki jako obrazki z Waymarked Trails (tylko poza regionami, pod naszymi szlakami), cieniowanie z AWS
Terrain Tiles; w regionach nadal tylko nasze dane. Mapa wraca do ostatniego widoku także poza regionami.
Bez trybu online: `--dart-define=BEZ_ONLINE=true`.
0.0.19 (1.12.2026): pasek „Szczyt: … / Dodaj do trasy” po wyszukaniu miejsca ma krzyżyk
(zamyka go razem z kółkiem), znika po 8 s i po dotknięciu mapy (dawniej zostawał na stałe, bo pasek
z przyciskiem we Flutterze domyślnie się nie chowa); tak samo pasek po pobraniu zdjęć lotniczych.
0.0.18 (1.12.2026): dane mapy online (strona i niepobrane regiony w telefonie) z prywatnego
bucketu Cloudflare R2 przez Workera, który wpuszcza tylko zalogowanych (token Firebase; bez niego 401
i żadnego odczytu z R2). Strona wymaga logowania, telefon prosi o nie przy starcie (pobrane regiony
działają bez konta, pobiera się je z GitHub Releases). Firebase Hosting ma już tylko kod strony.
0.0.17 (30.11.2026): przyciąganie punktu do nazwanego obiektu w promieniu zależnym od
powiększenia (ok. 36 px, najwyżej 150 m; dawniej zawsze 150 m, więc z bliska punkt wskakiwał na szczyt
obok) i nigdy do obiektu, na którym stoi już punkt trasy.
0.0.16 (30.11.2026): odcinek na przełaj między dwoma punktami trasy prowadzonej szlakami (kompas
w wierszu punktu albo menu punktu; linia przerywana, części liczone osobno i sklejane), trasa najpierw przez
punkt „przez”, potem do celu (odcinki z omijaniem dalszych punktów, nogos BRoutera), przewyższenia liczone
od dołka do szczytu w całości (dawniej ginęło do 5 m na każdej zmianie kierunku), podświetlenie punktu
znika po jego usunięciu i po „Wyczyść”.
0.0.15 (30.11.2026): wskazywanie miejsca z profilu także w nawigacji, wyszukiwanie po czeskich
i słowackich nazwach (litery bez znaków, nazwa oryginalna „o” z danych), prośba o pracę w tle bez ograniczeń
baterii, wysokość z barometru w nagraniach, mapa offline wzdłuż trasy (menu ⋮ trasy), mapa startuje bez
czekania na Firebase.
0.0.14 (30.11.2026): mapa tła dla całej Polski, Słowacji i Czech (`tlo.pmtiles` do z12, online),
kafelki z kilku regionów czytane równocześnie, punkty trasy także poza regionami, miejsce z profilu
wysokości pokazane na trasie, w szerokim oknie panel trasy po prawej i profil na dole, punkt z listy
wybierany kliknięciem („Pokaż na mapie” osobną ikonką), pierwszy punkt jako start albo cel
(dane `dane-2026-11-30b`).
0.0.13 (30.11.2026): jedna mapa ze wszystkich regionów, bez wybierania regionu – region pobrany
czytany z telefonu, niepobrany (z internetem) z serwera kawałkami (`mapychodzone.web.app/dane`; telefon:
lokalny serwer kafelków `lib/dane/serwer_kafli.dart`, strona: protokół `mozaika://` w `web/index.html`),
szlaki na granicach regionów łączone, punkty i wyszukiwanie ze wszystkich regionów, trasy offline albo
przez brouter.de, mapa wraca do ostatniego widoku; regiony: Polska, Słowacja, Czechy (dane `dane-2026-11-30`).
0.0.12 (30.11.2026): zwarty panel trasy (tryb z rozwijanej listy, powrót i unikanie stromych jako
ikony-przełączniki: jeden wiersz zamiast dwóch), regiony pogrupowane (Polska, Słowacja, Czechy; pole `grupa`
w katalogu), „Zmień region” z listą w grupach.
0.0.11 (29.11.2026): „Prowadź do trasy” w nawigacji po zejściu z trasy (dojście BRouterem, linia
przerywana), szlaki jako kafelki PMTiles (mniejsze paczki, strona czyta tylko widoczny fragment), przełęcze od z13,
strona przy pierwszej wizycie otwiera Tatry (dane `dane-2026-11-29b`).
0.0.10: wyszukiwanie szczytów, schronisk i przełęczy (🔍), zdjęcia lotnicze online
(Geoportal, ČÚZK) i offline wzdłuż trasy (menu ⋮ w panelu trasy), wyraźniejszy las (dane `dane-2026-11-29`).
0.0.9: plik GPX trasy (Zepp, inne aplikacje), nagrywanie wędrówek w tle (usługa
`Nagrywanie.kt`), „Moje wędrówki” ze statystykami i GPX; nawigacja przy wygaszonym ekranie (pozycje z usługi).
0.0.8: nawigacja po trasie („Prowadź”): następny przystanek i koniec trasy (odległość,
czas, podejścia), alarm wibracją po zejściu z trasy, ekran nie gaśnie; test w przeglądarce
`flutter build web --dart-define=SYMULACJA=true`.
0.0.7: kolejność punktów zmieniana przeciąganiem za uchwyt na liście; nowy punkt
„przez” trafia tam, gdzie najmniej wydłuża trasę (wcześniej przy kilku punktach ustawiał się w złej kolejności).
0.0.6: przytrzymanie palca pokazuje kółko i menu rodzaju punktu, zwijany panel trasy
z osobno przewijaną listą punktów; w przeglądarce mysz jak w programach do map (lewy = menu punktu,
prawy = przesuwanie, kółko nad panelem przewija panel), podświetlanie punktu z listy na mapie.
0.0.5: konto i trasy zapisane na koncie, wspólne dla telefonu i strony.
0.0.4: 7 regionów z polskimi górami (dane w formacie 3: poziomice, cieniowanie, przeszkody),
trasa na przełaj, wersja przeglądarkowa na https://mapychodzone.web.app.

## Co umie

- **menedżer regionów**: kilka regionów z [grekot/mapychodzone-dane](https://github.com/grekot/mapychodzone-dane)
  naraz (mapa bazowa PMTiles, szlaki i punkty GeoJSON, poziomice, model terenu, przeszkody, styl,
  dane tras BRouter `*.rd5` z brouter.de); pobieranie, aktualizacja (tylko zmienione pliki),
  usuwanie (wspólne `*.rd5` zostają), przełączanie regionu z menu mapy,
- pokazuje mapę bez internetu: szlaki w kolorach PTTK obok siebie, ścieżki, szczyty według rangi
  (najważniejsze od zoomu 8), schroniska, przełęcze, wiaty, źródła, **poziomice** (co 10/20/50 m)
  i **cieniowanie rzeźby terenu** (Copernicus DEM GLO-30),
- pozycja GPS z kierunkiem (po zgodzie na lokalizację),
- **trasa** liczona offline przez BRouter (profil `hiking-mountain`) w trzech trybach:
  Szlakami, Ze skrótami, Najkrócej (`hiking_routes_preference` 5 / 1 / 0; Najkrócej bez kary
  za trudność ścieżki), opcjonalnie **bez stromych podejść** (koszt podejść ponad 15 %);
  z tą opcją tryb liczy też tryby bliżej szlaków i bierze najkrótszy wynik; szlaki T4–T6
  dozwolone z ostrzeżeniem o trudnym terenie,
- tryb **Azymut**: trasa na przełaj z modelu terenu (A* na siatce ok. 25 m), omija urwiska i wodę
  z OSM oraz stoki powyżej 35° (25° bez stromych), podaje azymuty odcinków prostych i ostrzega
  o parkach narodowych i brodach,
- przytrzymanie palca: start, cel, potem **prowadź tędy** (punkt „przez”, nie jest celem),
  **przystanek** (cel pośredni, dzieli trasę na odcinki) albo nowy cel; **lista punktów** w panelu
  z „postaw w nowym miejscu” i „usuń”; dotknięcie punktu – zmiana rodzaju, przeniesienie,
  usunięcie; punkty przy nazwanych obiektach dostają ich nazwę,
- **powrót tą samą drogą** (ślad tam + ten sam ślad odwrócony),
- panel: długość, podejścia, zejścia, czas wg DIN 33466, profil wysokości, odcinki,
- **konto (dobrowolne)**: to samo co w Zakupach, Powrocie i Wadze (Firebase `zakupy-8ec54`, ekran z pakietu
  `wspolne`); „Zapisz” w panelu trasy i **Moje trasy** w menu – trasy w Firestore `trasy/{id}` z gotowym
  śladem, wspólne dla telefonu i strony (w telefonie działają też bez sieci).

## Budowa

```
phone\build_apk.cmd
```

APK: `phone\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk`.
Wydanie do Sklepu rodzinnego: tag `mapychodzone-vX.Y.Z` → `.github/workflows/release-mapychodzone.yml`.

Wersja przeglądarkowa: `phone\build_web.cmd` (Flutter web + dane z `mapychodzone-dane\build`),
test `node tool\web.mjs serwer 8090`, wydanie `npx firebase-tools deploy --only hosting`
(Firebase Hosting, projekt `zakupy-8ec54`, strona `mapychodzone`). W przeglądarce trasy liczy
brouter.de, a przytrzymanie palca to podwójne kliknięcie.

Firebase: `node tool\configure.mjs` zapisuje `lib/firebase_options.dart` (poza repozytorium) z
`android/app/google-services.json` i `tool/firebase-web.json`; CI bierze go z sekretu
`FIREBASE_OPTIONS_MAPYCHODZONE_B64`. Bez pliku aplikacja działa bez konta. Test z emulatorami Firebase:
`flutter build web --dart-define=EMULATOR=localhost` (Auth 9099, Firestore 8080).

Testy: `flutter test` w `phone` (trasa i DIN, katalog paczek, styl, magazyn regionów, PMTiles,
trasa na przełaj, zapisana trasa, mozaika regionów i tryb online, serwer kafelków telefonu przez
HTTP z siecią z błędami i glify: `test/serwer_kafli_test.dart`).

Telefon przez USB (debugowanie USB): port serwera kafelków aplikacji z `adb shell cat /proc/net/tcp`
(gniazdo `0A` na 127.0.0.1 z uid aplikacji), `adb forward tcp:P tcp:P` i zapytania z komputera
`curl http://127.0.0.1:P/mapa/7/71/43`; błędy MapLibre: `adb logcat -d | grep Mbgl`. Z wygaszonym
ekranem Android odcina aplikacji sieć (`APP_BACKGROUND`), więc kafelki z serwera dają wtedy 503.

Przed wydaniem zmian mapy obejrzeć na stronie (`node tool\web.mjs serwer 8090`, zalogowany) i na
telefonie: środek regionu (Tatry z13), granica regionu z bliska (Pieniny – Trzy Korony z12, Gorce –
Turbacz z12), widok z daleka (z7 Kraków–Tarnów–Kielce, z przesuwaniem tam i z powrotem), miejsce poza
regionami (Jura – Ojców z13) i za granicą (Alpy), a na telefonie też w trybie samolotowym w pobranym
regionie (mapa, szlaki i cieniowanie muszą być) i przy granicy z Ukrainą (Bieszczady, Lwów z7–z10:
nazwy w cyrylicy; w logcat nie może być `Failed to load glyph range`). Testy nie widzą wyglądu mapy (np. rozciągniętych
kafelków), a strona i telefon czytają kafelki osobnym kodem (`web/index.html` i `serwer_kafli.dart`).

## Układ kodu (`phone/lib`)

| Folder | Zawartość |
|---|---|
| `dane/` | katalog paczek, pobieranie z SHA-256, źródła danych: telefon (`Magazyn`) i przeglądarka (`ZrodloWww`) |
| `mapa/` | przygotowanie stylu (adresy `file://` albo `https://`, opcjonalne poziomice i teren) |
| `teren/` | czytnik PMTiles, model terenu z kafelków PNG terrarium |
| `trasa/` | BRouter (kanał `Trasy.kt` albo brouter.de), trasa na przełaj, model trasy, czas DIN 33466, nawigacja (rzut pozycji na trasę, zejście z trasy) |
| `pamiec/` | ostatni region w przeglądarce (localStorage) |
| `wedrowki/` | ślad wędrówki: statystyki, zapis w plikach, GPX, kanał do usługi nagrywania |
| `eksport/` | udostępnianie pliku (telefon: „Udostępnij”, przeglądarka: pobranie) |
| `konto/` | Firebase, zapisana trasa (ślad jako tekst), repozytorium tras w Firestore |
| `ui/` | ekrany: start, regiony, mapa z panelem trasy, Moje trasy i logowanie |

Android: `MainActivity.kt` (kanały `urzadzenie`, `trasy`, `pozycje`), `Trasy.kt` (BRouter), `Nagrywanie.kt` (usługa GPS),
`android/app/libs/brouter-1.7.10-ro.jar`.

## Licencje

- Dane mapy i szlaków: © OpenStreetMap contributors (ODbL); mapa bazowa: Protomaps (offline i API online).
- Tryb online: szlaki © Waymarked Trails (CC BY-SA), cieniowanie AWS Terrain Tiles (Mapzen i źródła danych wysokościowych).
- Poziomice i model terenu: Copernicus DEM GLO-30 © DLR e.V. 2010-2014 i © Airbus Defence and Space GmbH 2014-2018 (Copernicus, UE, ESA).
- [BRouter](https://github.com/abrensch/brouter) 1.7.10: MIT (jar i profil `hiking-mountain.brf`, `lookups.dat`).
- Fonty Noto Sans: SIL OFL (`assets/mapa/glify/OFL.txt`); ikony mapy: Protomaps basemaps-assets (MIT).
- [MapLibre Native](https://github.com/maplibre/maplibre-native) przez `maplibre_gl`: BSD-2-Clause.
