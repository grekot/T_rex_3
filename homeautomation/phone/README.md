# HomeAutomation – aplikacja na telefon

Aplikacja Flutter dla urządzeń domowych: termostat SmartTermostatOLED (ESP32-S3), a w kolejnych fazach światła
(`switch` / `dimmer`) i hub do urządzeń innych firm. Zastępuje ESP RainMaker i aplikację „ESP BLE Provisioning”.
Format danych opisuje kontrakt v2 [`docs/API.md`](https://github.com/grekot/SmartTermostatOLED/blob/main/docs/API.md)
w repozytorium firmware `grekot/SmartTermostatOLED` (lokalnie `C:\TMP\My_GIT\Termostat\SmartTermostatOLED\docs\API.md`).
To on jest źródłem prawdy.

- **Domy i domownicy** (pkt 12): właściciel zakłada dom, domownicy dołączają kodem zaproszenia; uprawnienia
  `view` / `control` / `config` na każde urządzenie.
- **Pulpity** (pkt 13): prywatne i wspólne, widżety z punktów danych `describe` (pkt 14), sceny.
- **Urządzenia**: kafelki ze stanem pogrupowane w pokoje, szczegóły i ustawienia techniczne.
- **W domu**: HTTP i WebSocket `/ws` bezpośrednio do urządzenia, wykrywanie przez mDNS `_homeauto._tcp` (TXT `type`).
- **Spoza domu**: Firebase Realtime Database w projekcie `zakupy-8ec54`, logowanie wspólnym kontem (pakiet `wspolne`).
- **Nowe urządzenie przez Bluetooth**: konfiguracja WiFi i parowanie w jednym kroku (kontrakt pkt 9).
- **Powiadomienia** o awarii czujnika i braku kontaktu: WorkManager co ~15 min.
- Pakiet Androida `pl.grekot.homeautomation`. UI jest po polsku. Podstawową platformą jest Android,
  a kod buduje się też na iOS (powiadomienia w tle na razie tylko na Androidzie).

## Wymagania

- Flutter 3.41+ (Dart 3.11), Android SDK (compileSdk 36), Node.js (do `tools/configure.mjs`).
- Pakiet [`wspolne`](../../wspolne/README.md) z tego repozytorium (`pubspec.yaml`: `path: ../../wspolne`).
- Telefon z Androidem 7+ i Bluetooth LE. Na iOS potrzebny jest Mac z Xcode.

## Uruchomienie

```bash
cd homeautomation/phone
node tools/configure.mjs    # lib/firebase_options.dart (bez google-services.json - zaślepka)
flutter pub get
flutter run                 # telefon podłączony przez USB/ADB
```

`lib/firebase_options.dart` i `android/app/google-services.json` są w `.gitignore`, więc po sklonowaniu
repozytorium trzeba najpierw uruchomić `node tools/configure.mjs`.

- **Bez konfiguracji Firebase** (zaślepka) aplikacja startuje od razu ekranem głównym i działa tylko w sieci domowej.
  Jest wtedy jeden „dom w telefonie”: pokoje i pulpity są zapisane lokalnie, bez domowników.
- **Z konfiguracją** najpierw pokazuje logowanie wspólnym kontem. Konto bez domu widzi ekran „Załóż dom /
  Dołącz kodem”; pokoje, pulpity i uprawnienia są w chmurze.

## Dom, domownicy i uprawnienia (pkt 12)

- **Dom** `homes/{homeId}` `{name, ownerUid}`. Pierwsze uruchomienie z kontem: **Załóż dom** (zostajesz właścicielem)
  albo **Dołącz do domu** kodem. Menu konta (ikona osoby w pasku): przełączanie domów, zmiana nazwy (właściciel),
  nowy dom / dołączenie, powiadomienia, wylogowanie. Wybrany dom telefon pamięta.
- **Wyjście z domu** (domownik): menu konta → „Opuść ten dom” (usuwa swój `access` i `members`).
- **„Domownicy”** (panel ☰, tylko właściciel):
  - lista z `members`; dotknięcie domownika → poziom domyślny `_all` (także dla nowych urządzeń) i wyjątki dla
    urządzeń (`view` / `control` / `config`, a przy ogólnym poziomie także „brak dostępu” = `"none"`, które odbiera
    jedno urządzenie), **Zapisz** → `homes/{h}/access/{uid}`; **Usuń z domu**;
  - **Zaproś**: poziomy dla nowej osoby → kod 8 znaków (`invites/{kod}` `{"homeId","createdBy","expiresAt","level"}`,
    ważny 24 h) do skopiowania. Zaproszenie niesie tylko poziom domyślny; wyjątki dla urządzeń aplikacja właściciela
    trzyma w `users/{uid}/inviteAccess/{h}/{kod}` i dopisuje do `access/{uid}`, gdy zobaczy nowego domownika
    (podpowiedź: niższy poziom domyślny, wyjątki w górę).
    Dołączający zapisuje **jedną operacją** (update wielu ścieżek) `members/{uid}` z kodem, `usedInvites/{kod}` i
    `access/{uid}/_all` = `level` (liść; przy `none` nic), potem `users/{uid}/homes/{h}`.
    Kod jest jednorazowy; zaproszenie kasuje właściciel.
- **Poziomy w aplikacji**: `view` - tylko podgląd (kontrolki wyszarzone, pasek „Masz tylko podgląd”); `control` -
  sterowanie (`power`, `target`, `mode`, `on`, `level`, `toggle`); `config` - także harmonogram, ustawienia, nazwa,
  WiFi, chmura, OTA, telefony. Aplikacja tylko ukrywa; **urządzenie pilnuje samo**, a jego odmowę
  (403 `forbidden`, `errors.<pole> = "forbidden"`, `lastCommand.errors`) aplikacja pokazuje jako „brak uprawnień”.
  Przez chmurę poziom bierze z `access` domu, w domu z poziomu tokenu telefonu (`GET /api/me`).
- Każde polecenie do chmury ma `"by": uid` (`homes/{h}/devices/{id}/commands`).

## Pulpity (pkt 13)

- **Ekran główny bez dolnego paska** (`dashboard_screen.dart`, `dashboard_panel.dart`): u góry tylko zakładki
  pulpitów (przewijane, wybrana na środku; przesunięcie palcem po kafelkach = sąsiedni pulpit, kreski pod zakładkami),
  strzałka **Wszystkie pulpity**, gdy zakładki się nie mieszczą, i **☰** (kropka = nowe powiadomienia). Panel ☰
  wysuwa się z góry: dom i menu konta, skróty **Urządzenia**, **Domownicy** (właściciel), **Powiadomienia** (liczba
  nowych), **Zegarek**, **Aktualizacje** (właściciel / bez konta), **Automatyki** (hub, `config`), opcje bieżącego
  pulpitu (edycja, ⋮: nazwa, sekcja, siatka 4, na starcie, kopia, usunięcie), nowy pulpit, **Kolejność i nazwy
  pulpitów** (strzałki w obrębie prywatnych / wspólnych, gwiazdka = na starcie). Edycja: pasek „EDYCJA · Pulpit …”
  z ⋮ i **Gotowe** („wstecz” też kończy edycję), przycisk **+ Kafelek**. Podgląd: `tool/preview/glowny_*.png`
  (`flutter test tool/preview/main_screen_preview_test.dart --update-goldens`).
- Prywatne `users/{uid}/dashboards/{homeId}/{id}` i wspólne `homes/{homeId}/dashboards/{id}` (zmienia tylko
  właściciel). **Otwieraj na starcie** (`users/{uid}/prefs/{homeId}.defaultDashboard`), **Kopiuj do moich**
  (wspólny → prywatny). Ostatnia lista pulpitów jest w telefonie, więc bez internetu pulpit od razu się pokazuje.
- Pusty dom: **Utwórz z moich urządzeń** (termostaty jako widżet „termostat”, światła jako przełączniki) albo pusty pulpit.
- **Widżety**: siatka 2 kolumn, rozmiary `1x1`, `2x1`, `2x2`. Widoki: `value`, `toggle`, `slider`, `stepper`, `status`,
  `chart` (historia z `history` w chmurze, ostatnie 24 h), `thermostat` (temperatura, nastawa − / +, grzanie), `scene`.
  Widżet urządzenia bez dostępu jest wyszarzony z kłódką, kontrolki ponad mój poziom są nieaktywne.
- **Wygląd kafelka** (`TileShell` w `lib/ui/dashboard_tiles.dart`): ikona-przycisk w kółku, nazwa, druga linia stanu,
  tło w kolorze akcentu (pomarańcz z motywu), gdy włączone / grzeje / zwarte; plakietki GRZEJE, MRÓZ, AWARIA,
  USTERKA. Kafelek bez treści na dole: ikona u góry, nazwa i stan na dole. Na dwa wiersze - większa ikona.
- **Dwie strefy dotyku**: ikona wykonuje akcję główną (przełącz, wszystkie kanały, scena), reszta kafelka otwiera
  arkusz szczegółów (pełna kontrolka punktu, wykres 24 h, przejście do urządzenia); termostat i węzeł
  wielokanałowy - od razu ekran urządzenia. Zmiana widoczna od razu (zanim urządzenie odpowie), z wibracją.
- **Rodzaje** (z punktów `describe`, bez nowych pól w kontrakcie): jedno wyjście (`toggle` + `onN`), wszystkie wyjścia
  węzła (`toggle` + `on` na urządzeniu z `channels` > 1: przycisk na kanał z nazwą, „2 z 4”, ikona wł./wył.
  wszystkie, plakietka usterki wejścia; 1×1 - same numery), stan wejścia (`status` + `inN`: zwarte / rozwarte,
  usterka z `inNFault`), wartość z ikoną (`value`), suwak (ikona przełącza `on` ściemniacza), plus / minus,
  wykres (pole pod linią), termostat, scena.
- **Rozszerzony układ (pkt 13.1)**: siatka 4 kolumn × 64 px (`"grid": 4`; nowe pulpity od razu, stare - menu
  „Nowy układ” albo karta w edycji: `toGrid4()` przelicza dawne rozmiary), rozmiary 1×1…4×4 (`w`, `h`), kafelki
  w pierwszym wolnym miejscu (`packGrid4`). Pasek 4×1: wszystko w jednej linii, suwak obok nazwy. Rozmiary do
  wyboru (`sizesFor`, ustawienia kafelka, kreator i przycisk w rogu): 1×1, 1×2, 1×4, 2×1, 2×2, 2×3, 2×4, 4×1…4×4;
  wąskie 1×2 / 1×4 tylko dla `value`, `toggle`, `status`, `slider`, `level` (ikona u góry, nazwa i stan pod nią,
  pasek na środku). Kreator „+ Kafelek” na pulpicie z siatką 4 daje od razu `w`/`h` (wcześniej dawne `1x1` = 2×2).
  **Sekcje** z
  nagłówkami (pulpit startowy - sekcja na pokój; w edycji: nowa sekcja, zmiana nazwy, kolejność, usunięcie;
  przeciągnięty kafelek przechodzi do sekcji, nad którą go upuszczono). **Podsumowanie** nad pulpitem
  (`lib/ui/dashboard_summary.dart`): pigułki świateł („Wyłącz wszystkie”), grzania i alarmów (awaria czujnika,
  usterka wejścia, brak kontaktu).
- **Ustawienia kafelka 13.1** (arkusz, części rozwijane): kolor (`color`, z tego samego wzoru co motyw), rozmiar
  ikony, druga linia (stan / ostatnia zmiana / inny punkt / nic), dotyk ikony i kafelka, pytanie przed akcją,
  szybkie sterowanie (`features`: suwak, − / +, tryby, kanały, trend), wybrane kanały węzła (`points`), napisy
  stanu (`labels`), wskaźnik (min / max, strefy, znacznik celu), wykres (zakres, przełącznik zakresu, do 3 serii -
  gładka / schodkowa / pasy stanu, linia odniesienia). Pola nieznane tej wersji (także `view`) zostają w JSON-ie.
- **Pokrętło** (`dial`, `lib/ui/tile_charts.dart`): półokrągły suwak do `setpoint`, przeciąganie po łuku z krokiem
  z `describe`, polecenie po puszczeniu palca, kropka z wartością bieżącą (dla `target` - temperatura).
  **Wskaźnik** (`gauge`): łuk tylko do odczytu ze strefami. **Wykres**: `TileChart` - kilka serii, zakres 6 h -
  30 dni (historia z `hours`). **Słupki** (`series` `"line":"bars"`, `"agg":"avg|min|max|on"`): do 24 h słupek na
  godzinę, 7 / 30 dni - na dzień (`historyBars`, wg zegara, ostatni przedział jaśniejszy); `on` = czas włączenia
  z ułamków próbek (np. `heat` 0-1 co 15 min → „3,5 h” grzania dziennie), oś od zera; domyślnie stan → `on`,
  liczba → średnia. Ustawienia wykresu: Linia / Słupki i rodzaj słupka.
- **Poziom** (`level`, `LevelBar`): zbiornik, ciśnienie, bateria - słupek wypełniany od dołu (kafelek wyższy niż
  szerszy: 1×2, 1×4, 2×3, 2×4) albo od lewej. Zakres (`levelRange`): `min`/`max` kafelka („Pusty przy” / „Pełny
  przy”), potem `min`/`max` punktu z `describe`, potem `%` → 0-100; `min` > `max` = odwrócony (czujnik odległości
  w zbiorniku). Strefy (czerwony przy niskim poziomie, za mało / dobrze / za dużo), `show: percent` - procent
  zapełnienia. **Pionowy suwak**: `slider` na wysokim kafelku rysuje się jak jasność w telefonie (przeciąganie
  i dotyk, krok z `describe`, polecenie po puszczeniu palca).
- **Grupa, pogoda, hub (pkt 13.1)**: `group` - kilka wyjść (`members`) jednym kafelkiem: „2 z 5”, ikona wyłącza
  wszystko, gdy coś świeci (inaczej włącza), przycisk na każde wyjście (nazwa kanału z modułu, jak kanały węzła),
  dotyk - lista z przełącznikami; członkowie bez `control` albo bez połączenia pomijani (przycisk wyszarzony). `weather` - `outdoor` termostatu: temperatura, ikona i opis (numer ikony termostatu 1-9
  albo kod OpenWeatherMap), „sprzed N min”, na kafelku 4×3 wykres z historii `out`; z `device` = hub (pkt 11 „Pogoda
  w hubie”) - `weather` ze State huba (miejsce w tytule, noc - księżyc, odczuwalna), na większym kafelku prognoza
  (`HubForecastView`: godziny co 3 h i dni, wąsko - dni w wierszach) z `GET /api/weather` albo
  `homes/{h}/devices/{hubId}/weather` (`HubForecasts`, pamięć 15 min); nad prognozą wiersze `astro` (wschód–zachód,
  oświetlenie księżyca, „pełnia za N d”) i `air` (AQI z kolorem poziomu, UV, pyłki), gdy zostaje miejsce na prognozę.
  Gotowe kafelki huba: „Jakość powietrza” (`value` `air.aqi`), „Indeks UV”, „Księżyc” (`astro.moonIllum`). `hub` - urządzenia dostępne /
  wszystkie, automatyki, trwające sceny, ostatnie wykonanie, plakietka BEZ CHMURY; dotyk - ekran huba.
- **Brama / furtka** (`gate`): `device` + `point` (kanał impulsowy `action` albo zwykły `onN`), `sensor`
  `{"device","point"}` (np. kontaktron `inN`, także z innego urządzenia), `labels` (domyślnie „Zamknięta / Otwarta”;
  aktywne wejście = drugi napis), `confirm` - domyślnie pyta („Otworzyć?” / „Zamknąć?”), `false` wyłącza. Ikona -
  impuls (`onN: true`) albo przełączenie (`toggleN`), potem „W ruchu…”, aż czujnik się zmieni (do 40 s); plakietka
  usterki czujnika (`inNFault`). Kreator: „Brama / furtka” (`GateEditorScreen`) albo gotowy kafelek „Brama: …” dla
  kanału impulsowego; czujnik i napisy w arkuszu kafelka.
- **Pokój** (`room` = id z `homes/{h}/rooms`): temperatura i wilgotność z urządzeń pokoju (najpierw termostat), „2 z 5
  świateł”, plakietka GRZEJE; ikona gasi światła pokoju (`on: false`), dotyk - lista urządzeń z przełącznikami.
- **Wykres temperatury i jasność diod** (gotowe kafelki): „Wykres temperatury (linia)” dla termostatu (zaraz pod
  kafelkiem termostatu) i dla każdego węzła, którego `temp` / `hum` mają w `describe` pole `history`; „Jasność diod
  przycisków” switch4 - suwak `indicator.on` (wartość z Config, zapis `{"indicator":{"on","off"}}`, poziom `config`).
- **Kilka wartości** (`values`, pkt 13.1): do 6 pozycji `items` `{"device","point","label"?,"labels"?}` z dowolnych
  urządzeń w jednym kafelku (np. temperatura i wilgotność z dwóch modułów). Etykieta, jednostka i miejsca po
  przecinku z `describe` (nazwy kanałów z Config), stany jako „wł.” / „wył.”, wg rodzaju wejścia albo `labels`;
  układ wg rozmiaru (w jednej linii, kolumny, siatka - treść się zmniejsza, nie wychodzi poza kafelek). Dotyk
  pozycji - jej urządzenie, pozycja `switch` z `control` przełącza; urządzenie niedostępne wyszarza tylko swoją
  pozycję. Kreator: „Kilka wartości” na liście urządzeń (`ValuesEditorScreen`), zmiana w arkuszu kafelka.
- **Termostat na pulpicie**: dotyk kafelka termostatu otwiera arkusz (`lib/ui/thermostat_sheet.dart`) z zakładkami
  Sterowanie (jak ekran termostatu), Harmonogram i Ustawienia (te same ekrany, wymagają `config`). Kafelek
  **Harmonogram** (`schedule`, pkt 13.1): „Komfort do 22:30, potem eko 18°”, „Ręcznie · nastawa”, „Wyłączony”,
  „nadpisane”; od 4×2 pasek dzisiejszego planu z bieżącą godziną; dotyk - arkusz na zakładce Harmonogram.
- **Nazwy kanałów i wejść** na kafelkach, w kreatorze i w grupach: najpierw z Config modułu (`chN.name`,
  `inputK.name`), potem z `describe`, na końcu „Kanał N”. Opis urządzenia jest pobierany na nowo po każdej zmianie
  Config (`descriptionVersion`), więc zmiana nazwy w ustawieniach modułu od razu widać na pulpicie.
- **Gotowe kafelki** (kreator, po wyborze urządzenia, `tilePresets`): termostat (duży, pokrętło, temperatura
  z wilgotnością, wskaźnik wilgotności, wykres 24 h, pogoda), węzeł (wszystkie wyjścia, każdy kanał, każde wejście),
  światło (przełącznik, pasek i pokrętło jasności), hub (stan). Pod nimi - wybór punktu jak dotąd.
  **Grupa wyjść** - osobna pozycja na liście urządzeń (`GroupPickerScreen`); członków zmienia arkusz kafelka.
- **Edycja na siatce** (ołówek): te same kafelki co na pulpicie, z obrysem. Dotyk - arkusz ustawień z podglądem na
  żywo (`lib/ui/tile_settings.dart`): podpis, ikona, rozmiar, wygląd (z pasujących do punktu z `describe`),
  Wcześniej / Później, Duplikuj, Edytuj scenę, Usuń. Przytrzymanie i przeciągnięcie - siatka 4: jak na ekranie
  głównym telefonu, obrys pokazuje, gdzie kafelek stanie, a pozostałe rozsuwają się na żywo (`arrangeGrid4`:
  przykryte idą w zwolnione miejsce, inaczej na najbliższe wolne pole); po upuszczeniu cała sekcja zostaje
  przypięta tak, jak w podglądzie; przy krawędzi ekranu lista sama się przewija. Siatka 2: kafelek zajmuje miejsce
  tego, na który go upuszczono. Uchwyt w rogu - kolejny rozmiar (1×1 → 2×1 → 2×2).
- Podgląd pulpitu do obrazka (prawdziwe czcionki, jasny i ciemny motyw):
  `flutter test tool/preview/dashboard_preview_test.dart --update-goldens` → `tool/preview/pulpit_*.png`,
  `edycja_*.png`, `siatka4_*.png`.
- **Ikony**: każdy widżet ma ikonę przed nazwą - domyślną z punktu danych i typu urządzenia (np. kanał `on2` -
  żarówka, `in3` - przycisk, `temp` - termometr, scena - gwiazdki) albo wybraną z katalogu (~60 ikon w grupach:
  oświetlenie, ogrzewanie, sprzęty, miejsca, czujniki, sceny, urządzenia; `lib/ui/app_icons.dart`). Wybór: krok
  „wygląd” przy dodawaniu albo menu widżetu → **Ikona**; zapis w JSON-ie widżetu jako `"icon":"<klucz>"`.
  Urządzenia (węzły) mają ikonę na kafelku - domyślną dla typu albo wybraną (przytrzymanie kafelka → **Ikona**).
  W domu w chmurze ikona urządzenia jest w `homes/{h}/deviceIndex/{id}/icon` - wspólna dla domowników i zegarka,
  zmienia ją tylko właściciel (domownik nie ma opcji **Ikona**); bez konta - w telefonie. Widżety całego
  urządzenia (termostat, `on`) biorą ikonę urządzenia; kolejność: ikona widżetu → urządzenia → domyślna.
- **Tryb edycji** (ołówek): przeciąganie za uchwyt, menu widżetu (rozmiar, podpis, usunięcie), **+ Widżet** w 3 krokach:
  urządzenie → punkt danych z `GET /api/describe` (w chmurze `devices/{id}/describe`; gdy urządzenie milczy - znane
  pola wg typu) → wygląd, rozmiar i podpis.
- **Sceny** (`homes/{h}/scenes/{id}` `{"name","actions":[…]}`, ARCHITEKTURA pkt 4.6): układa właściciel (bez konta -
  każdy), domownicy wybierają gotowe; widżet wskazuje `sceneId`. Akcje: ustawienie urządzenia (`device` + `set`),
  przerwa (`delay`), inna scena, z hubem także powiadomienie i krok „Jeśli…” (jak w automatykach). **Uruchom**: gdy
  w domu jest hub z moim `control` - polecenie `{"runScene": id}` do huba; bez huba telefon wysyła akcje po kolei
  z moimi uprawnieniami (przerwy do 60 s, dłuższe i krok „Jeśli…” tylko hub). Akcje i pola nieznane tej wersji
  zostają w scenie bez zmian.
  Scenę układa się z puzli (`BlockEditorScreen.scene`, ten sam edytor co automatyki): u góry jest jej nazwa zamiast
  „Kiedy”, nie ma stosów, włącznika ani „gdy już trwa”. Półka pokazuje bloki z listy `blocks` huba; bez huba tylko to,
  co wykona telefon (urządzenia, przerwa do minuty, inna scena). Próba ▶ w domu pyta hub (`POST /api/automations/test`
  z krokami sceny), nic nie zapisuje i niczym nie steruje. Szkice scen są osobno od szkiców reguł
  (`scene_drafts_{dom}`). Dawny formularz: menu sceny na liście albo menu edytora, „Edytuj w formularzu”.
  Na stronie WWW scen na razie nie ma.
  Błędy (np. brak uprawnień) wracają w komunikacie.

## Widżety na ekranie telefonu (Android)

Widżety systemowe, niezależne od pulpitów w aplikacji. Na ekranie telefonu: przytrzymanie → Widżety → HomeAutomation.
- **Urządzenie lub scena** (jedna kratka) i **Kilka pozycji** (do 6, rozciągany). Przy dodawaniu ekran wyboru
  (`lib/home_widgets/widget_config.dart`, przy kilku domach wybór w pasku); na Androidzie 12+ przytrzymanie widżetu → zmiana.
- **Pozycje**: wyjście (cały włącznik, wszystkie wyjścia węzła albo jeden kanał; kanał impulsowy wysyła impuls),
  termostat (temperatura, nastawa, grzanie; dotknięcie otwiera jego ekran), scena (jak na pulpicie: przez huba,
  bez huba akcje po kolei z telefonu), czujnik (`sensor`: urządzenie typu `sensor`, np. Bluetooth przez hub, albo węzeł
  z `temp` / `hum` w State; duża pierwsza wartość, pod nią dwie kolejne - domyślnie temperatura, wilgotność,
  ciśnienie, reszta wg `describe`, bez `rssi`, bateria na końcu; bez opisu znane pola; `online: false` = przygaszony
  „Niedostępny · ostatni odczyt”; dotknięcie otwiera ekran urządzenia). Pomarańczowe tło = włączone / grzeje,
  przygaszone = brak kontaktu.
- **Wygląd pozycji** (`widget_look.dart`, przycisk ⚙ przy wybranej pozycji): podpis, ikona z katalogu aplikacji
  (usługa rysuje ją do PNG - `icon_png.dart`, `iconPng` w kratce; bez tego ikona zapasowa Androida; domyślnie
  ikona wybrana dla urządzenia), kolor (`amber|blue|green|red|purple|grey`: tło włączonej kratki i kolor ikony),
  czujnik - główna wartość i do 2 pod nią (albo nic), termostat - pod temperaturą nastawa / wilgotność / nic,
  wyjście - dotknięcie przełącza albo otwiera urządzenie. Podgląd kratki na żywo. Pola w pozycji: `label`, `icon`,
  `color`, `main`, `more`, `tap`. **Z pulpitu**: kafelek pulpitu jako gotowa pozycja (`itemFromTile`: wartość /
  wskaźnik / poziom / wykres czujnika, kilka wartości z jednego urządzenia, wyjście, termostat, scena) z jego
  podpisem, ikoną, kolorem i wartościami - kopia, późniejsza zmiana kafelka nie zmienia widżetu.
- **Wykres** (`chart`, `widget_chart.dart`): pozycja „Wykres: <punkt>” dla punktów z `history` w `describe` (bez
  opisu - temperatura termostatu) i kafelek wykresu z pulpitu (pierwsza seria, zakres, słupki). Usługa czyta historię
  z chmury (`loadHistory`) i rysuje obrazek tym samym kodem co kafelek (`renderChartPng`: linia z wypełnieniem albo
  słupki, `historyBars`); w kratce nazwa, ostatnia wartość i „min – max · 24 h” (słupki: bieżący przedział
  i „najwięcej …”), obrazek pod tekstem (`widget_chart` w `widget_cell.xml`). Odświeżanie co 15 min
  (`chartRefresh`, jak zapis historii), po `describe` urządzenia; wygląd: zakres 6 h - 30 dni, linia / słupki
  (stan, np. grzanie - od razu słupki z czasem włączenia), kolor. Bez konta w chmurze - „Wykres wymaga konta
  w chmurze”. Dotknięcie otwiera urządzenie. Podgląd obrazków: `tool/preview/widget_chart_preview_test.dart`.
- **Na żywo**: `LiveWidgetService.kt` to usługa pierwszoplanowa `specialUse` (stałe, ciche powiadomienie „Widżety na
  żywo”) z osobnym silnikiem Fluttera (`homeWidgetServiceMain`). `WidgetRuntime` używa tych samych `DeviceHub` i dróg
  co aplikacja (lokalnie → chmura), z połączeniami tylko do urządzeń z widżetów (`DeviceHub.wanted`; przy scenach także
  hub i urządzenia scen). Przy zgaszonym ekranie połączenia są zamykane, po zapaleniu wracają; zmiana sieci = nowy wybór drogi.
- **Bez usługi** widżet pokazuje ostatni stan (`SharedPreferences` po stronie Androida). Rusza po restarcie telefonu,
  po dotknięciu widżetu i po otwarciu aplikacji. Producenci telefonów potrafią ubijać usługi: gdy stan przestaje się
  zmieniać, trzeba wyłączyć optymalizację baterii dla aplikacji.
- **Uprawnienia** jak wszędzie: poziom z domu albo tokenu, odmowę urządzenia widać na kratce przez kilka sekund.
- Usługa to drugie połączenie telefonu z urządzeniem obok otwartej aplikacji.
- **Kafelki szybkich ustawień** „Dom 1-4” (pasek rozwijany z góry; `QuickTiles.kt`, `QsTile1-4`, w manifeście
  `BIND_QUICK_SETTINGS_TILE`): pozycję ustawia panel ☰ → „Szybkie ustawienia” (`quick_tiles_screen.dart`, ten sam
  wybór i wygląd co widżet, jedna pozycja), zapis jako widżet o id -1…-4 (`HomeWidgetStore`). Stan liczy i dotknięcia
  wykonuje `WidgetRuntime` jak dla widżetów (`render` z kluczem ujemnym → `TileService.requestListeningState`);
  kafelek pokazuje podpis, wartość / stan, ikonę (`iconPng`) i włączony / wyłączony / niedostępny. Wyjście i scena
  działają od razu (także przy zablokowanym telefonie), termostat, czujnik i wykres otwierają urządzenie; bez
  ustawienia - otwiera aplikację. Usługa działa także dla samych kafelków (`QuickTiles.addedIds`), ustawień
  niedodanych kafelków nie kasuje (`widgetIds` + `allIds`).

## Diagnostyka urządzenia (pkt 3c)

Ekran urządzenia → **Diagnostyka** (`diag_screen.dart`, poziom `config`; hub, węzły, termostat - wszystko z lib/HomeNode;
bez czujników BT i urządzeń innych firm). Zakładka **Stan**: wersja, czas pracy, ostatni restart (powód po polsku,
awaryjny na czerwono), liczniki od pierwszego uruchomienia (uruchomienia, watchdog, awarie, spadki napięcia, restarty
strażnika łącza huba z ostatnim powodem), pamięć (wolna, najmniej od startu, największy blok, PSRAM), aktualizacje
(partycja, okres próbny, powroty), ostatnie błędy („12 min temu · 12× pod rząd”), awarie ze zrzutem (start, powód,
zadanie, adres) z **Usuń zrzut i listę awarii** (`DELETE /api/coredump`). W domu z `GET /api/diag`, poza domem kopia
z chmury `homes/{h}/devices/{id}/diag` (co 15 min). Zakładka **Dziennik** (tylko w domu): `GET /api/log` (ostatnie
~16 kB; **Wczytaj cały dziennik**, gdy urządzenie ma więcej - hub od 0.3.67 trzyma kilka dni), wyszukiwanie, kopiowanie,
błędy na czerwono, najnowsze na dole. Na stronie WWW: ostatnie 40 kB dziennika huba.

Konfiguracja jest w `SharedPreferencesAsync` (`home_widgets`) razem z domem, więc usługa rusza bez internetu.

## Pulpit zegarka (pkt 13a)

Ikona zegarka na pasku pulpitu (tylko z kontem). Osobny od pulpitów telefonu, dla każdego domu i zegarka:
`users/{uid}/watchDashboards/{homeId}/{watchId}`.
- **Zegarek**: lista z `users/{uid}/watches` (zgłasza się sam przy uruchomieniu aplikacji „Dom”); gdy żadnego nie ma -
  model z wbudowanej listy Amazfit (T-Rex 3, Balance, Cheetah Pro, GTR 4, Active 2, T-Rex Ultra, GTS 4, Active,
  GTS 4 Mini, Bip 5; rozdzielczości w `lib/models/watch.dart`).
- **Strony** z tytułem, kafelki `half` / `full` / `big`, widoki `value`, `toggle`, `stepper`, `status`, `thermostat`,
  `scene`. Kafelek dodaje się jak widżet pulpitu (urządzenie → punkt z `describe` → wygląd), potem menu: rozmiar,
  podpis, przeniesienie na inną stronę, usunięcie; przeciąganie za uchwyt. **Zapisz** zapisuje cały pulpit
  (`watch` = ekran, dla którego układano, `updatedAt`); „Usuń pulpit zegarka” - zegarek wraca do listy urządzeń.
- **Podgląd** w kształcie i rozdzielczości zegarka, przeskalowany i przewijany palcem, z wartościami na żywo.
  Układ to port 1:1 `watch/utils/layout.js` (wiersze 88/186 px, odstęp 10, nagłówek 40, start 92; na okrągłym
  szerokość wiersza = cięciwa w miejscu, gdzie wiersz da się przewinąć najbliżej środka, minus 14 px, 220-400 px).
  Test `watch_test.dart` porównuje wynik z `layout.js`.
- **Bluetooth (bez telefonu)** (pkt 15.1): „Połącz zegarek z hubem (Bluetooth)” - tylko zegarek, który się zgłosił,
  w sieci domowej, poziom co najmniej `control` huba: `POST hub/api/remotes {"kind":"watch","watchId","name"}` tokenem
  tej osoby → `users/{uid}/watches/{watchId}/ble` `{"homeId","hub","id","slot","key"}` (klucz czyta tylko ta osoba)
  i lista punktów `homes/{h}/remotes/{id}` `{"kind":"watch","ownerUid","name","hub","cfgVer","points"}`. Punkty
  z pulpitu zegarka po kolei (`watchRemotePoints`): termostat = `temp`, `target`, `mode`, `power`, `heating`, scena =
  `runScene` huba z `arg`, bez powtórzeń, do 128. Każdy zapis pulpitu: `cfgVer` + 1 w chmurze i `PUT hub/api/remotes/{id}`
  (w sieci domowej; tylko `points`, `cfgVer`, `name`, do 4 kB - dłuższa lista: Set `reload` i hub bierze ją z chmury). Ostrzeżenie, gdy kafelek wskazuje urządzenie, którego hub nie zna (lista z `GET /api/devices`,
  poza domem wg `via`). „Odłącz”: `DELETE hub/api/remotes/{id}` + usunięcie `remotes/{id}` i `ble`.
- **Konto dla zegarka** (Domownicy, właściciel; `PRZEGLAD.md` #9): aplikacja Dom w Zepp trzyma refresh token konta,
  a główne konto otwiera też Zakupy, Wagę itd. Ekran zakłada osobne konto e-mail (podpowiedź `ja+zegarek@…`) w drugiej
  instancji Firebase - telefon zostaje zalogowany głównym kontem - i dołącza je do domu jednorazowym kodem (10 min,
  `_all: control`, potem kod skasowany). Pulpit zegarka jest prywatny (`users/{uid}/watchDashboards`), więc kopia
  idzie pod konto zegarka; po zmianach pulpitu wystarczy powtórzyć zapis (ten sam e-mail i hasło - konto już jest
  domownikiem, odświeża się poziom i pulpit). Hasła telefon nie zapamiętuje. Bez zmian w regułach bazy.

## Urządzenia i pokoje

- **Urządzenia**: sparowane w tym telefonie oraz te z domu w chmurze (`homes/{h}/devices`, typ w `info/type`).
  Domownik nie może wylistować `homes/{h}/devices` (reguły), więc bierze listę z `homes/{h}/deviceIndex`
  (`{"type","name","via"?}`), którą aplikacja właściciela zapisuje przy dodaniu urządzenia, zmianie nazwy i uzupełnia
  z `devices` (typ huba i `via` przenosi z `info`). Reguły biorą typ huba i przynależność do huba właśnie stąd.
  Urządzenie znane tylko z chmury jest sterowane przez chmurę, a do sterowania w domu trzeba je sparować.
- **Usuwanie** (menu kafelka - przytrzymanie / prawy przycisk): „Usuń z telefonu” (sparowane tutaj - token);
  „Usuń z domu” (właściciel, urządzenie z listy domu w chmurze, także martwe, np. po resecie): potwierdzenie, jedną
  operacją `deviceIndex/{id}`, `devices/{id}` i `deviceAccounts/{uid} = id` (`removeDeviceFromHome`; reguły: `.write`
  właściciela na `homes/{h}`, bez zmian), sparowane w telefonie - też token, wyjęcie z pokoju; urządzenie za hubem -
  w sieci domowej „Usuń też z huba” (`DELETE /api/devices`), poza nią informacja, że zostaje w hubie. `commands`
  i `history` zostają (reguły nie dają ich kasować właścicielowi; bez wpisu w `deviceIndex` nikt ich nie czyta).
- **Kafelki**:
  - termostat: temperatura, nastawa, płomień przy grzaniu, ostrzeżenie o awarii; dotknięcie otwiera ekran termostatu;
  - włącznik / ściemniacz: przełącznik i suwak jasności; dotknięcie kafelka przełącza, ikona ⚙ otwiera szczegóły;
  - przełącznik wielokanałowy z wejściami (pkt 10.1, np. węzeł `switch4`: 4 kanały, 8 wejść zwieranych do masy):
    kafelek steruje wszystkimi kanałami (`on` / `toggle`) i pokazuje „Włączone: 2 z 4”; w szczegółach przełącznik
    na każdy kanał i stany wejść (z `describe`), a w sekcjach **Kanały** (nazwa, stan po zaniku zasilania) i
    **Wejścia** (nazwa, tryb: przycisk / łącznik - każda zmiana / łącznik - położenie, steruje kanałem: brak / 1-N);
    usterka wejścia (`inNFault`: ponad 30 zmian w 5 s, wejście zablokowane, samo wraca po 60 s) - ostrzeżenie na
    kafelku („Usterka wejścia 2”), baner na ekranie urządzenia i oznaczone wejście; atrapa: klawisze `x1`…`x8`;
  - firmware `switch4` 1.4 (rozpoznawany po `indicator` / `tempWarn` w Config): kanał impulsowy (`pulse`, w
    `describe` `kind: "action"`) jako przycisk „Impuls”, odliczanie `chNOffIn` / `chNWait` na ekranie (co sekundę,
    lokalnie między State) i w drugiej linii kafelka („wył. za 5 min”), „Pokaż, który to” (`identify`, poziom
    `control`), baner przegrzania (`overheat` / `overheatOff`, temperatura w obudowie), liczniki łączeń i godzin
    przy kanale z zerowaniem; w ustawieniach kanału rodzaj (zwykły / impulsowy), wyłączanie po czasie i ponowne
    naciśnięcie (wyłącza / odlicza od nowa), minimalna przerwa; w wejściu rodzaj (`kind`: ikona i opis stanu,
    np. „otwarte”), czujka ruchu, kilka kanałów, długie naciśnięcie (`longOut`), styk NC (`invert`); sekcja
    **Diody i temperatura** (jasność diod, progi `tempWarn` / `tempOff`). Plakietki GORĄCO / PRZEGRZANIE na kafelku
    wyjść, a w podsumowaniu alarmy „przegrzanie” i „zalanie” (wejście rodzaju `leak`). Starszy firmware - jak wcześniej;
  - inne typy: szczegóły zbudowane z `describe` (lista punktów z kontrolkami wg rodzaju i poziomu dostępu);
  - typ nieobsługiwany (np. hub): kafelek informacyjny.
- **Pokoje** (`homes/{h}/rooms/{roomId}` `{"name","order","devices":[…]}`, pkt 8.3), zmienia je właściciel domu:
  - ikona domu z „+” w pasku tworzy pokój;
  - przytrzymanie kafelka: przeniesienie do pokoju albo do nowego pokoju, wyjęcie z pokoju, kolejność (wcześniej/dalej),
    usunięcie z telefonu;
  - menu pokoju: zmiana nazwy, wyżej/niżej, usunięcie;
  - urządzenia spoza pokoi są w sekcji „Bez pokoju”.

  Ten sam układ widzi zegarek (`../watch`).

## Hub (pkt 11, ARCHITEKTURA pkt 4.4-4.6)

Kafelek huba pokazuje „Hub · 3/4 urządzeń”; dotknięcie otwiera **ekran huba**:
- stan (urządzenia dostępne, sceny, automatyki, łącze, chmura, ostatnie wykonanie); gdy hub nie zna czasu -
  „Z telefonu” (`POST /api/time`);
- **Wymiana huba** (kontrakt „Kopia konfiguracji”; właściciel, w domu jest inny hub, ten hub w sieci domowej z `config`;
  `hub_replace.dart`, `hub_replace_screen.dart`): wybór starego huba → kopia `homes/{h}/hubBackups/{stary}` (data,
  firmware, urządzenia - tylko id, nazwa, rodzaj, bez tokenów i haseł; ponad 1280 kB albo - przez internet - ponad ok. 48 kB: blokada z wyjaśnieniem,
  hub sprzed 0.3.56 przyjmuje 64 kB) →
  `POST nowy/api/backup/restore` (wynik: urządzenia, ustawienia, pominięte z powodem) → `deviceIndex/{id}/via` na nowy:
  `via` == stary, a także wszystko z kopii i z `GET /api/devices` nowego huba, co jest w `deviceIndex` (puste albo inne
  `via` dawało nowemu hubowi 401 przy lustrze, 2026-12-11), odwołania do starego id w pulpitach (wspólnych i moich), automatykach
  i scenach (nowy `updatedAt`), pilotach / zegarkach (`hub`), wyjątki dostępu domowników, `via` w telefonie, strony
  i czujniki zegarów (Set, gdy dostępne) → „Wyłącz stary hub” (urządzenia wrócą w ciągu ok. 5 min) i po potwierdzeniu
  usunięcie starego huba z domu (opcjonalnie z kopią). Zegarki i piloty Bluetooth przechodzą z kluczami i działają bez
  parowania (kopia i nowy hub od 0.3.56); ekran zegarka sam poprawia `ble.hub` na hub z wpisu pilota;
- **Klucz kopii** (właściciel; hub od 0.3.68, API.md pkt 11; `backup_key.dart`, `backup_key_setup.dart`, `backup_key_card.dart`,
  `backup_key_screen.dart`): kopia ustawień huba w chmurze zaszyfrowana kluczem, który ma tylko aplikacja (szyfrowany magazyn
  systemu) i kartka z kodem odzyskiwania (28 znaków). Zakładanie w domu: kod → przepisanie → hub zapisuje kopię nowym kluczem
  obok dotychczasowej → aplikacja odczytuje ją z chmury i potwierdza → hub usuwa poprzednią. Można przerwać w każdym kroku.
  Karta na ekranie huba ostrzega, gdy kopię zaszyfrowano innym kluczem albo znów leży jawna. „Pokaż kod”, „Sprawdź kod”,
  „Nowy klucz”, usuwanie jawnych kopii dawnych hubów (lista i osobne potwierdzenie). „Wymiana huba” otwiera kopię kluczem
  z telefonu albo kodem i mówi, czyj klucz obowiązuje w nowym hubie. Kod nie trafia do schowka, dziennika ani komunikatów;
  na Androidzie ekran ma blokadę zrzutów (`secret_view.dart`), na stronie kod żyje tylko w otwartej karcie.
  Podgląd ekranów: `flutter build web -t tool/web_demo/backup_demo.dart`;
- **Urządzenia huba** (w domu): `GET /api/devices` (dostępność, błąd, „w chmurze” / „tylko w domu”), przełącznik
  (`POST /api/devices/{id}/set`, `202 pending` = urządzenie odpowie za chwilę), „Do chmury” (właściciel wpisuje
  `deviceIndex/{id}` z `via`; to samo na ekranie urządzenia za hubem - sekcja „Chmura”: „W chmurze przez <hub>” /
  „Tylko w domu” + „Do chmury”, także spoza domu (hub = ten, który ma urządzenie na liście `GET /api/devices`, inaczej
  jedyny hub domu, a zapamiętany w telefonie tylko, gdy jest jeszcze w domu - `findDeviceHub`; „Przez hub” z id
  i ostrzeżeniem, gdy tego huba nie ma już w domu); czujnik Bluetooth i urządzenia innych firm bez opcji węzła:
  WiFi, ntfy, telefony, firmware), usuwanie (z wpisami w bazie); **Szukaj w sieci**: `GET /api/discover` co 1 s, aż
  `scanning: false`, dodanie z nazwą, hasłem (Shelly, Tasmota) i kanałem; Tuya - komunikat (faza 4); własny węzeł
  (`ownNode`) - wskazówka „sparuj w telefonie, potem Przypisz do huba” (token wystawia węzeł, bez niego hub odpowie
  „Zły token węzła”);
  **Czujniki Bluetooth** (pkt 11 „Czujniki Bluetooth”, przez węzły `btnode`): ikona Bluetooth na liście urządzeń huba
  (`HubBleScreen`) - `POST /api/ble/scan` (120 s), `GET /api/ble/seen` co 1,5 s: czujniki BTHome z podglądem wartości
  („21,6 °C · 45 % · bateria 87 %”), sygnałem i węzłem, „szyfrowany - potrzebny klucz”; bez węzła btnode online -
  komunikat. Dodanie: nazwa i dla szyfrowanych klucz (32 hex, wklejanie) → `POST /api/devices` `adapter: ble`,
  `deviceId` = MAC; właściciel wpisuje `deviceIndex` z `type: sensor` (nowy `DeviceType.sensor`). Na liście: węzeł,
  bateria, „Zły klucz urządzenia” z poprawieniem klucza. Przyciski czujnika (`kind: button` w `describe`) - wyzwalacz
  automatyk: krótko / podwójnie / potrójnie / długo;
  **Czujnik WiFi (zasilanie USB)** (pkt 15.7, `btsensor` 1.3.0+, hub 0.3.35+): ikona USB na liście urządzeń huba
  (`BleWifiSensorScreen`) - instrukcja (najpierw ekran, potem zasilanie; okno 3 min) i ostrzeżenie o baterii (2 × AAA
  ok. 2-3 tygodnie); `HA_ble-*` tylko z sygnałem ≥ −60 dBm (jeden - od razu, kilka - wybór), security 1 bez PoP,
  `ha-pair` `{"client","hub":{"id","ip"}}` (`Provisioner.haPairSensor`, odpowiedź bez tokenu), sieć i hasło
  (`WifiChooser`, wspólny z „Nowe urządzenie”), dopiero po `connected` `POST /api/ble/scan` i `GET /api/ble/seen`:
  nowy czujnik w `paired` → nazwa i `POST /api/devices {"adapter":"ble","deviceId","paired":true,"name"}`, już dodany
  w `paired` (nowy klucz, w hubie `error: "key"`) → to samo `POST` z dotychczasową nazwą, bez pytania (ten sam wpis),
  albo `link: "wifi"` bez `error: "key"` w `GET /api/devices` (klucz bez zmian). Ekran czujnika z `link: "wifi"`: „Wróć na Bluetooth” (Set `link: "bt"`);
  **Bramka Bluetooth** (węzeł `btnode`, `DeviceType.btnode`, ikona Bluetooth): „Przypisz do huba” daje hubowi token
  `config` (jak inne węzły; `control` tylko termostat). Ekran bramki (`BtNodeSection` zamiast listy z `describe` -
  `scanAll` przełącza hub): układ Bluetooth (`bleOk`, `bleFw`, `bleUptime`), połączenia zegarków teraz (`bleConns`),
  rozgłoszenia na minutę, szukanie w toku, łącze z hubem (`GET /api/ble/seen` `nodes`: odebrane / zgubione), błędy
  UART (`linkCrcErrors`); przez hub (w domu, co 15 s): czujniki z `state.via` = ta bramka z wartościami i siłą sygnału
  (dotknięcie - ekran czujnika), „W zasięgu: N nowych czujników” i „Dodaj czujnik Bluetooth” (`HubBleScreen`),
  zegarki i piloty z `GET /api/remotes` (`via`, `lastUsed`; starszy hub - bez tej części). Kafelek: „Bramka Bluetooth ·
  2 połączenia”, „Układ Bluetooth nie odpowiada”. Typ nieznany zapisywał się do 1.6.0 jako `""`, a `""` czytało się
  jak termostat (API 1) - teraz termostat to tylko brak pola, a urządzenie z typem nieznanym bierze typ z
  `GET /api/info` po połączeniu lokalnym i zapisuje go. Atrapa: `dart run tool/fake_device.dart --type btnode`;
  **Sonoff (eWeLink)** (pkt 11 „eWeLink LAN”, urządzenie zostaje w eWeLink): „Szukaj w sieci” → Sonoff → aplikacja
  pobiera z konta eWeLink klucz (`devicekey` = `localKey`), nazwę, liczbę i nazwy kanałów, użytkownik potwierdza.
  Moduł wielokanałowy (`strip`) to jedno urządzenie z `channels` 2-4. Błąd `key` na liście („Zły klucz urządzenia”) -
  dotknięcie albo menu „Zmień klucz urządzenia” → „Pobierz nowy klucz i zapisz” (POST z tym samym `id`). Klucz można
  też wkleić ręcznie (UUID, 36 znaków; na komputerze daje go `tools/ewelink_klucze.py` z repozytorium firmware);
- **Konto eWeLink** (ikona klucza w „Szukaj w sieci” albo przycisk w oknie dodawania; `lib/data/ewelink_*.dart`,
  `lib/ui/ewelink_*.dart`): podłącza się raz. Na dev.ewelink.cc trzeba mieć aplikację OAuth 2.0 z adresem
  przekierowania `http://127.0.0.1:8765/ewelink` (ten sam co w skrypcie); jej APPID i APP SECRET wpisuje się w
  aplikacji, a hasło tylko na stronie eWeLink w przeglądarce.
  - Na czas logowania (najwyżej 5 min) aplikacja nasłuchuje na `127.0.0.1:8765`, sprawdza `state` i od razu wymienia
    kod na tokeny, bo kod jest ważny 30 s. Na Androidzie trzyma ją wtedy usługa pierwszoplanowa
    `EwelinkLoginService` - bez niej system uśpiłby aplikację pod przeglądarką.
  - Token dostępu działa 30 dni, odświeżania 60 dni. Aplikacja odświeża je sama przy pobieraniu klucza; po dłuższej
    przerwie wystarczy zalogować się ponownie, bez wpisywania APPID.
  - APPID, APP SECRET i tokeny są tylko w szyfrowanym magazynie urządzenia (`flutter_secure_storage`), nie w Firebase
    i nie w hubie. „Odłącz konto” kasuje je; Sonoffy w hubie działają dalej.
  - Urządzenia szuka się po `deviceId`, potem na listach wszystkich domów konta, z odstępem co najmniej 500 ms między
    zapytaniami. Sonoffa bez włączonej „Kontroli LAN” hub nie widzi, więc nie ma go na liście (podpowiedź „Nie
    widzisz swojego Sonoffa?”);
- **Harmonogram wyjścia** (ekran światła / przełącznika, `output_schedule_section.dart`): stałe godziny „Pn–Pt 6:30
  włącz” na całe urządzenie (`on`) albo kanał (`onN`); wpis = automatyka huba z jednym wyzwalaczem `time` + `days`,
  bez warunków, z jedną akcją `set` (`OutputSchedule`), nazwa „Harmonogram: <urządzenie> - włącz … 06:30”. Takie
  automatyki z edytora automatyk też się tu pokazują. Włączanie / wyłączanie wpisu, zmiana, usunięcie; bez huba -
  wyjaśnienie. Zapis jak automatyki: w domu w hubie, poza domem w chmurze + `reload`.
- **Wyłącz / włącz za…** (pkt 11, `output_timer.dart`): jednorazowe odliczanie w hubie - sekcja „Odliczanie” na ekranie
  wyjścia (aktywne timery urządzenia z czasem do końca i „Anuluj”, wybór kanału, 5 min - 2 h albo własny czas;
  „Wyłącz za…”, „Włącz za…” i „Włącz na…” = timer wyłączenia w hubie, potem włączenie od razu) i
  przytrzymanie kafelka wyjścia; na kafelku dopisek „wył. za 25 min”. W domu `POST/DELETE /api/timers`, poza domem
  Set huba `timerAdd` / `timerCancel` (`HubTimers`). Timery z State huba (`timers`); hub bez tego pola - opcji nie ma.
- **Automatyki**: w domu wprost w hubie (`/api/automations`: diagnostyka - pominięte reguły, wschód/zachód, czas;
  „Uruchom teraz”; dziennik), poza domem `homes/{h}/automations/{id}` z `updatedAt` i Set `{"reload":true}`.
  Edytor z puzli (`lib/blocks/`): blok „Kiedy”, pod nim kroki, warunki w sześciokątach, pomiary w owalach. Klocek
  podnosi się po przytrzymaniu (myszą od razu), dotknięcie klocka na półce dokłada go bez przeciągania; dotknięcie
  białego pola - wybór z listy. Urządzenie wybiera się w dwóch krokach (`block_places.dart`): najpierw lista urządzeń
  z pokojem i modelem, potem to, co ma wybrane; z jedną możliwością wybiera się od razu, a szukanie obejmuje wszystko.
  Pojedyncze „jeżeli … to” zapisuje się w `if` reguły. Próba ▶ liczy przebieg
  w telefonie i niczym nie steruje. Niezapisana reguła zostaje jako szkic na tym urządzeniu. Blok, którego aplikacja nie zna, jest
  szary i zapisuje się bez zmian; bloki spoza podstawowych pokazują się dopiero, gdy hub poda je w `blocks`: „lub”
  (`any`), „i” w innym operatorze (`all`), „nie” (`not`), pomiar zamiast liczby w porównaniu (`cmpPoint`), „czekaj, aż”
  (`wait`), „powtórz” (`repeat`), „zakończ regułę” (`stop`), „Pomiń blok” (`skip`, blok zostaje w regule blady).
  Dotknięcie „i” zmienia je na „lub”. Najwyżej 2 poziomy „jeżeli” i „powtórz” razem, 5 poziomów operatorów. W domu
  warunki w próbie ▶ liczy hub (`POST /api/automations/test`, też niczym nie steruje), a telefon tylko wtedy, gdy hub
  nie odpowie albo jest starszy. Szerokie
  okno: półka z lewej, po prawej zaznaczony blok i przebieg próby, Delete, Ctrl+Z / Ctrl+Y. Czynności bloku (usuń,
  powiel…): prawy przycisk myszy, a bez bocznej kolumny pasek pod regułą z „Usuń” i „⋯” (w telefonie to samo).
  „Kiedy” usuwa się jak każdy blok, także przeciągając do kosza; pusty czeka na nowe zdarzenie.
  Klocek upuszczony na pustym tle zostaje na boku, przygaszony, i się nie wykonuje („Odłóż na bok” w menu bloku; z Shiftem
  albo „z blokami poniżej” idzie też wszystko pod nim, a pierwszy klocek takiej grupy przenosi ją całą). W szerokim oknie
  leży tam, gdzie go upuszczono, na telefonie pod stosami w części „Na boku”. Takie bloki są tylko w pamięci tego
  urządzenia (`RuleDrafts.aside`), osobno od szkicu: zostają po „Zapisz” i po zapisie z formularza, nie trafiają do huba
  ani chmury, a znikają razem z automatyką albo sceną.
  Automatyka może mieć kilka stosów, każdy z własnym „Kiedy”. W hubie to osobne reguły o wspólnym `group` (id pierwszej)
  i `order`; aplikacja pokazuje je jako jedną pozycję i zapisuje tylko zmienione. Formularz ich nie edytuje.
  Timer (gdy hub ma `timer` w `blocks`): kroki `{"timer":nazwa,"start":s}`, `"reset":true`, `"cancel":true` i zdarzenie
  `{"timer":nazwa}`.
  Sygnały (gdy hub ma `event` w `blocks`): „Kiedy przyjdzie sygnał” i krok „wyślij sygnał” to `{"event":nazwa}`, nazwa
  1-32 bajty UTF-8. Nazwy aplikacja zbiera z reguł, scen i Config paneli (`models/signals.dart`); pod blokiem „Kiedy”
  pisze, kto sygnał wysyła. „żaden klawisz go nie wysyła” tylko wtedy, gdy zna reguły i Config wszystkich paneli.
  Zmienne (gdy hub ma `var` w `blocks`): nazwane wartości tak / nie albo liczba, trzymane w hubie i wspólne dla
  automatyk i scen. Definicje z Config, wartości ze State (`data/hub_vars.dart`, `models/hub_var.dart`), zmiana przez Set
  `varDef` / `vars`. Grupa „Zmienne” na półce, nowa zmienna także z pola wyboru w bloku, ekran „Zmienne” z listy
  automatyk (przed usunięciem pokazuje, co z niej korzysta), kafelek na pulpicie. Próba ▶ zmienia tylko kopię wartości.
  Działania (gdy hub ma `calc` w `blocks`, `models/calc.dart`): owale `+ − × ÷`, reszta, mniejsza, większa, zaokrąglij, bez
  znaku w „Operatory”, jeden w drugim do 5 poziomów, w „ustaw … na”, „zmień … o” i po obu stronach porównania. Nowe
  działanie obejmuje to, na co spadło; stuknięcie znaku go zmienia. „ustaw [tak / nie] na” przyjmuje też warunek
  (`{"set":{"if":[…]}}`) i inną wartość tak / nie. Liczenie i zaokrąglanie jak w hubie, sprawdzane wspólnymi przykładami.
- **Panel ścienny** (`panel_pages.dart`): akcja klawisza to urządzenie, scena albo „Automatyka” (sygnał; tylko gdy
  panel ma `event` w `keyActions`, a hub w `blocks`). Stamtąd „Ułóż automatykę” zapisuje klawisz i otwiera puzle
  z gotowym „Kiedy”. „Wygląd kafli” (`look`: `keys` / `oled`) jest, gdy `describe` panelu ma ten punkt; podgląd strony
  rysuje kafle tak jak panel.
  „Edytuj w formularzu” (menu reguły) - dawny edytor: kiedy (godzina z dniami, wschód/zachód z przesunięciem, stan
  urządzenia z „przez N s”, przycisk / wejście węzła krótko / podwójnie / długo albo od razu `down` / `up` / `change`,
  po scenie), tylko jeśli (pora, dni, dzień / noc, stan), wtedy (ustaw urządzenie - także „Przełącz” kanału:
  `toggle` / `toggleN`, przerwa, scena, powiadomienie z wagą, wpis w dzienniku, krok
  „Jeśli…”: `{"if":[warunki],"then":[…],"else":[…]}` - warunki jak „tylko jeśli” bez „trwa od”, najwyżej 2 poziomy,
  dotknięcie bloku go edytuje); przerwa także z ułamkiem, tryb „Nowe wyzwolenie liczy od nowa” (`mode: restart`);
  opisy z nazwami kanałów i wejść z modułu; błędną regułę hub odrzuca z listą problemów. „Z szablonu”
  (`automation_templates.dart`): wejście jednego węzła steruje wyjściem drugiego - przycisk, łącznik schodowy, łącznik
  (dwie reguły), czujka na czas. `down` / `up` / `change` i `mode` wymagają firmware huba z tymi funkcjami;
- **Sceny** (wykonuje je hub; akcja „Powiadomienie” tylko z hubem); po zapisie w chmurze `updatedAt` i `reload`;
- **Położenie domu** (Set `location`, podpowiedź z ustawień pogody termostatu albo „Z telefonu” - kanał
  `pl.grekot.homeautomation/location`, przybliżona lokalizacja na żądanie) - wschód i zachód w automatykach, pogoda;
- **Pogoda** (hub z polem `weather` w State / Config): włączenie i nazwa miejsca (Set `weather {enabled, place}`, place
  do 32 B); bez położenia domu po zapisie od razu okno położenia. W edytorze automatyk hub z pogodą jest na liście
  urządzeń warunków / wyzwalaczy stanu - tylko punkty `weather.*`, `astro.*`, `air.*` (np. „najniższa temperatura w 24 h
  < 0”, „AQI > 60”); `calendarNotifyAt` (Config) - godzina przypomnień z kalendarza;
- **Dwa źródła pogody** (hub 0.3.43+, `source` w Config `weather` albo w State `weather`; `weather_compare.dart`):
  - wybór w oknie „Pogoda”: Open-Meteo / MET Norway (yr.no), Set `weather {…, source}`; „teraz używane” i ostrzeżenie,
    gdy hub jedzie na zapasowym źródle (`source` w State ≠ wybrane); na liście źródło przy bieżącej pogodzie;
  - **Porównanie prognoz** (`WeatherCompareScreen`, `GET /api/weather/compare`, tylko w sieci domowej - bez lustra
    w chmurze): bieżąca obu źródeł, różnica temperatur w 24 h (średnia, największa), opad 24 h, wykres temperatur
    i opadu, tabela 24 h i 7 dni (min / max, opad, szansa opadu - MET jej nie podaje, ikona); szerokie okno - 24 h
    i 7 dni w dwóch kolumnach; `404 weather_off` → `WeatherOffException` z komunikatem;
- **Ostrzeżenia i alerty** (hub 0.3.44+, któreś z pól `warnings` / `alerts` / `today` w Config; `hub_warnings.dart`,
  `hub_warnings_screen.dart`; lokalnie i przez chmurę - State i Config huba):
  - na ekranie huba pod pogodą bieżące ostrzeżenia IMGW ze State `warnings` (karta w kolorze stopnia 1-3, „do 18:00”
    / „od jutro 06:00 do …”, prawdopodobieństwo, treść), alerty `alerts` (przymrozek / deszcz, do kiedy) i dzień
    liturgiczny `today` (święty, nazwa dnia, sigla czytań);
  - „Ostrzeżenia i alerty”: IMGW włącz / wyłącz, użyty powiat (`county`, `countyName`), TERYT 4 cyfry albo puste (powiat
    z położenia); przymrozek (`frostBelow` -10…5 °C co 0,5), deszcz (`rainMm` 0,05…5 mm w 15 min, `rainDryH` 0-12 h);
    dzień liturgiczny. Każda zmiana - Set całego obiektu (`warnings`, `alerts`, `today`);
- **Ostatni odczyt** (pod paskiem połączenia na ekranie urządzenia, `RouteChip`, `DeviceController.lastInfoAt`):
  `seenAt` od huba (pkt 11, urządzenia huba), `lastSeen` z chmury (urządzenia bez huba), lokalnie - ostatni stan
  z WebSocketu; „12:31 · 3 min temu”, „wczoraj 23:05”. Nie służy do oceny offline (to `online` / `lastSeen`).
- **Zegar-termometr `clock`** (pkt 10.2, `clock_section.dart`, `clock_settings.dart`, `clock_pages.dart`,
  `clock_buttons.dart`, model `models/clock.dart`): ekran urządzenia - pokój (temp., wilg., ciśn., komfort, „rozgrzewanie”,
  „awaria czujnika”), pogoda teraz, „Pokaż ekran” (`showScreen`), „Pokaż, który to”; ustawienia: **Ekrany** (włączanie,
  kolejność przeciąganiem, czas, ×1-×4 na głównym, przejście `cards|slide|cover|fade|none` z podglądem), **Jasność i noc**
  (`lux|both` tylko z czujnikiem światła; zegar z dwoma ekranami z `display.balance` w Config - suwak „Korekta jasności
  ekranów” -30..30 % co 5 %, >0 prawy jaśniejszy, <0 lewy, ogólna jasność bez zmian),
  **Pogoda i jednostki** (z huba; lokalizacja awaryjna „jak hub” / „z telefonu”), **Czujnik** (surowa i po korekcie,
  `tempOffset`, `humOffset`, `comp`), **Zegar** (sekundy, `dateFormat` `long|short`),
  **Strony z widżetami** (do 4, siatka 4×3, podgląd 320×240 w stylu C, tylko urządzenia znane hubowi zegara - `via` i
  `GET /api/devices` huba; „Z pulpitu telefonu…” - pulpit albo sekcja, sterowanie jako stan, sceny pominięte; przy
  zapisie `label`, `unit`, `decimals`, `labels`, `min`/`max` z `describe`, `room` → `items` + `members`, `thermostat` /
  `hub` → `points`; limity 10 widżetów, 24 pary, 6 kB; nowa strona trafia do `screens.list`), **Przyciski zdalne**
  (automatyki huba z `owner` = zegar: wejście / przycisk → krótko / podwójnie / długo → ekran albo polecenie).
  **Poranne podsumowanie** (zegar z `morning` w Config, `ClockMorningPage`): `mode` `off|alarm|time|both`, `at` „HH:MM”,
  `min` 1-60; zegar bez budzika (salonowy, brak `alarms`) - tylko wyłączone / o godzinie (`alarm` z Config pokazane
  jako wyłączone, `both` jako o godzinie). Dane podsumowania (ostrzeżenia, alerty, dzień liturgiczny) daje hub 0.3.44+.
  **Zdjęcia** (`photo_sync.dart`, `clock_photos.dart`, pkt 10.2 „Zdjęcia”): ekran `photo` w pokazie, „Podpis pod
  zdjęciem” (`photos.caption`), czas pokazu (`photos.showS`: 0 = jak inne ekrany, 5-300 s), stan „N zdjęć na zegarze ·
  ostatnio HH:MM” albo „Zainstaluj aplikację Zdjęcia…”. Synchronizacja: lista mostu aplikacji „Zdjęcia”
  (`http://127.0.0.1:8765/clocks.json` z czasem dodania `added`, a przy 404 - `/manifest.json` starszych Zdjęć),
  `GET /api/photos` zegara, DELETE spoza listy (i ponad `max`), PUT brakujących
  i ze zmienionym podpisem (kadr `/p/<id>.jpg?w=&h=` z rozmiaru zegara, najpóźniej dodane najpierw - bez `added`
  najnowsze zdjęcia, najwyżej 6, `503 busy` -
  ponowienie co 1 s do 10 razy, `507 full` - koniec); podpis wspomnienia bez końcówki „ · RRRR”. Tylko zegary z własnym
  tokenem ≥ `control` w sieci lokalnej. Zadanie WorkManager `homeautomation-photos` (co 15 min, z siecią) - osobne od
  powiadomień, zarejestrowane, dopóki jest zegar, który może mieć ekran `photo`; wynik per zegar w SharedPreferences
  (`photo_sync_<id>`, `photo_bridge`). Atrapy: `FakeClock` (`/api/photos`), `tool/fake/fake_photo_bridge.dart`.
  Przeglądanie (1.30.0, Set `photo`: `next` / `prev`): ◀ ▶ „Przeglądaj na zegarze” na stronie „Zdjęcia”, pozycje
  w „Pokaż ekran” i akcje przycisków zdalnych `photo:next` / `photo:prev` (`clockPhotoCommands`, `clockActionSet`) -
  tylko gdy ekran `photo` jest w pokazie.
  Zmiana zdjęcia (1.32.0, Config `photos.changeMin`, zegar biurkowy 0.9.2+): lista „Zmiana zdjęcia” na stronie
  „Zdjęcia” (`clockPhotoChangeOptions`; ukryta, gdy firmware nie ma pola).
  Spalone (1.33.0, `seen` w `GET /api/photos`, zegar biurkowy 0.9.3+): zdjęcie obejrzane przy przeglądaniu na zegarze
  `planPhotoSync` stawia na końcu kolejki (`burned` w `photo_sync_<id>`, póki jest w liście mostu) - zegar dostaje
  w jego miejsce kolejne z listy; bez zamienników zostaje.
  Kafelki: „Zegar - pokój” (ikona pogody z zegara), wykres temperatury, ciśnienie, na zewnątrz. Atrapa:
  `dart run tool/fake_device.dart --type clock`.
- **Kalendarz domu** (☰ → Kalendarz, z kontem; `calendar_screen.dart`, `homes/{h}/calendar/{id}`, pkt 11): wywóz śmieci
  (ikona `mixed|plastic|paper|glass|bio|bulky`, lista dat do 60, „Wiele dat naraz” - wklejony harmonogram gminy:
  `12.11`, `12.11.2026`, `2026-11-12`, `12 listopada`; „Usuń minione”), urodziny (data z rokiem, co rok, wiek), inne
  daty (`repeat` `none|yearly|monthly|weekly|biweekly`), „Przypomnij dzień wcześniej” (`notify`, wysyła hub). Lista po
  najbliższym terminie („jutro”, „za 3 dni”, „kończy 11 lat”, „potem jeszcze 2”);
- ustawienia wspólne (chmura - łączenie zapisuje też `deviceIndex/{hubId}` `{"type":"hub"}`, telefony, firmware, WiFi).

**Przypisz do huba** (ustawienia węzła albo termostatu, w domu, poziom `config`): węzeł wystawia hubowi token
(`POST /api/clients`), aplikacja przekazuje go hubowi (`POST /api/devices` `ownNode`) i wpisuje `deviceIndex/{id}`
z `via`. Termostat dostaje token `control` i `"mirror": false` - tylko do automatyk.

**Powiadomienia z domu** (`homes/{h}/notifications`, akcja `notify`): dzwonek z liczbą nieprzeczytanych na pulpicie
i powiadomienia telefonu z zadania w tle (co ~15 min, nowe od ostatniego sprawdzenia).

Atrapa: `dart run tool/fake_device.dart --type hub --port 8084` (urządzenia, wykrywanie Shelly / Tasmota,
automatyki i sceny z `updatedAt`, dziennik, czas; host `.98` = urządzenie odpowiada z opóźnieniem).

## Dodawanie urządzeń

**Dodaj urządzenie** daje dwie drogi.

### Nowe urządzenie – Bluetooth (kontrakt pkt 9.2)

Urządzenie w trybie konfiguracji (pierwsze uruchomienie, reset fabryczny albo po `wifi/reset`) rozgłasza
`HA_<id>` i pokazuje 8-znakowy kod PoP. Kroki w aplikacji:
1. Skan BLE z filtrem `HA_` i wybór urządzenia.
2. Kod PoP. Sesja **security 1** Espressif Unified Provisioning: X25519, klucz XOR SHA-256(PoP),
   jeden ciągły strumień AES-256-CTR.
3. **`ha-pair`** `{"client":…,"uid":…}` → `{"id","type","token","api","access":"config"}`: token telefonu
   (przypisany do konta) zapisany od razu, urządzenie sparowane, ten telefon ma pełny dostęp.
4. Skan sieci (`prov-scan`), wybór sieci (albo ukryta), hasło → `prov-config` set + apply →
   odpytywanie stanu aż `connected` (z adresem IP) albo `auth_error` / `ap_not_found`.
   Pusta lista sieci - drugi skan sam po 1 s, potem przycisk „Szukaj sieci ponownie”.
5. Urządzenie wyłącza Bluetooth. Aplikacja znajduje je przez mDNS (albo pod IP ze stanu) i zapisuje adres.
   Hub z kablem (pkt 9.5, `ha-pair` z `"network":"ethernet"`): bez kroków 4 (skan i wybór WiFi) - zaraz po
   `ha-pair` szukanie przez mDNS po id; hub wyłącza Bluetooth ok. 3 s po `ha-pair`.
   Gdy po `apply` łącze Bluetooth zerwie się przed odczytem stanu (urządzenie kończy konfigurację - np. zegar
   salonowy; `FlutterBluePlusException` „Device is disconnected”), to nie błąd: szukanie przez mDNS po id
   z `ha-pair`; błąd („rozłączyło Bluetooth, zanim potwierdziło…”, powrót do szukania) tylko bez urządzenia w sieci.

Protokół jest w `lib/provisioning/`, w Dart na `flutter_blue_plus` (1.x, licencja BSD). Gotowy pakiet
`flutter_esp_ble_prov` nie obsługuje własnych endpointów, a `ha-pair` jest własny. Endpointy rozpoznaje po
deskryptorze 0x2901 charakterystyk usługi `021a9004-0382-4aea-bff4-6b3f1c5adfb4`. Protobuf jest kodowany
ręcznie: numery pól z `.proto` ESP-IDF 5.1.

### Kod QR z naklejki (pkt 9.1)

**Dodaj urządzenie → Skanuj kod QR**: kod w formacie Espressif
`{"ver":"v1","name":"HA_<id>","pop":"<PoP>","transport":"ble|softap","security":1}`.
- `ble` - aplikacja szuka przez Bluetooth urządzenia o nazwie `name` i od razu łączy się kodem `pop`
  (bez listy i przepisywania kodu); `softap` - łączy telefon z siecią `name` (hasło = `pop`), dalej jak niżej.
- Nieznane pola są pomijane, `ver` inne niż `v1` - „Nieobsługiwany kod QR”. Treść kodu można też wkleić
  (ikona klawiatury, np. z logu urządzenia `WiFi: QR {...}`).
- Skaner: [`mobile_scanner`](https://pub.dev/packages/mobile_scanner) (BSD-3), na Androidzie ML Kit z Google Play
  Services (`dev.steenbakker.mobile_scanner.useUnbundled=true` w `android/gradle.properties`, APK większy tylko
  o ~600 KB); uprawnienie aparatu: Android z wtyczki, iOS `NSCameraUsageDescription`.

### Nowe urządzenie bez Bluetootha – SoftAP (pkt 9.4)

Np. węzeł `switch4` (ESP32-S2). **Dodaj urządzenie → Nowe urządzenie bez Bluetootha**:
1. Kod z naklejki (PoP, 8 znaków hex; aplikacja zamienia na małe litery).
2. Telefon łączy się z siecią urządzenia `HA_<id>` (WPA2, hasło = PoP): Android 10+ `WifiNetworkSpecifier`
   (system pokazuje sieci `HA_*` do wyboru) + `requestNetwork` + `bindProcessToNetwork`, iOS `NEHotspotConfiguration`
   (prefiks `HA_`, uprawnienie Hotspot Configuration w `Runner.entitlements`). Kod natywny: `MainActivity.kt`,
   `AppDelegate.swift`, kanał `pl.grekot.homeautomation/wifi`. Starszy telefon: „Jestem już połączony” po ręcznym
   połączeniu z siecią w ustawieniach.
3. Ten sam protokół co Bluetooth (security 1, `ha-pair`, skan, `prov-config`), tylko przez
   `POST http://192.168.4.1/<endpoint>` (`lib/provisioning/softap_transport.dart`), z ciasteczkiem `session=`;
   status czytany z ponowieniami.
4. Po `connected` aplikacja zwalnia sieć `HA_*`, czeka na restart urządzenia (~3 s) i szuka go przez mDNS.

**Zmiana sieci WiFi** urządzenia z `"prov":"softap"` prowadzi tą samą ścieżką (sieć `HA_<id>`).
Węzeł bez chmury (`"cloud":false` w `/api/info`) nie ma sekcji „Połącz z chmurą” - do chmury przez hub.

### Urządzenie już w sieci – kod z ekranu (pkt 2)

Dla kolejnych telefonów: wybór z listy mDNS albo adres ręcznie, `POST /api/pair/start`, 6 cyfr z ekranu.
Urządzenie bez ekranu (`"pair":"pop"` w `/api/info`): kodem jest PoP z naklejki (8 znaków hex, wielkość liter
bez znaczenia); węzeł bez chmury daje nowemu telefonowi `control`, poziom zmienia właściciel w „Telefony”.
Każdy telefon dostaje **własny token**. Z kontem aplikacja wysyła w `pair/confirm` także `idToken` Firebase:
urządzenie daje najpierw `view`, sprawdza konto i nadaje poziom z `access` domu - aplikacja czeka na to,
odpytując `GET /api/me` (komunikat „Sprawdzanie uprawnień konta…”).

### Token dla komputera (pkt 2a)

Ikona komputera na zakładce „Urządzenia” → **Wyślij token do komputera**: na PC `python tools/pair_pc.py` pokazuje
kod QR `{"ver":"v1","kind":"pc-token","url","secret","name"}` (ważny 5 min; inny kod - „to nie ten kod”; adres musi
być w sieci domowej). Aplikacja pokazuje urządzenia, w których telefon ma `config` i zna adres; dla każdego wybranego
`POST /api/clients {"name":"komputer <nazwa>","access":"config"}`, potem jedno `POST <url>`
`{"secret","devices":[{"id","type","name","host","token"}]}` (`403` zły sekret, `410` po 5 min). Komputer zapisuje
`tokens.json` dla `tools/ota.py`; token komputera widać i usuwa się w „Telefony”.

### Zmiana sieci WiFi (pkt 9.3)

W ustawieniach urządzenia (sekcja „Urządzenie”, tylko w sieci domowej): **Zmień sieć WiFi** wysyła
`POST /api/wifi/reset`, a potem prowadzi ten sam kreator Bluetooth, ograniczony do tego urządzenia.
`ha-pair` zwraca ten sam token.

## Ustawienia wspólne dla każdego urządzenia

`DeviceAdminSection`:
- chmura: połącz / odłącz, stan z `GET /api/cloud`;
- zmiana sieci WiFi;
- aktualizacja firmware (OTA);
- **Telefony** (`/api/clients`, wymaga `config`, w domu): lista sparowanych telefonów z poziomem i kontem;
  dotknięcie - ręczna zmiana poziomu (`PATCH`, np. bez chmury; przy chmurze urządzenie bierze poziom domownika
  z `access`); usunięcie unieważnia token; **Token** - nowy token bez parowania dla huba albo skryptu (`POST`),
  pokazany raz;
- **Powiadomienia na telefon** (pkt 3d, `config`, w domu): urządzenie samo wysyła alarm przez ntfy (awaria czujnika,
  mróz, nieudana aktualizacja, akcje automatyk huba) - od razu, bez czekania na WorkManager. Ekran: włącz/wyłącz,
  temat (kopiuj adres), **Subskrybuj w ntfy** (`ntfy://<serwer>/<temat>`, bez aplikacji ntfy - strona tematu, potem
  adres do schowka), **Wyślij próbne**, nowy losowy temat, własny serwer i token (tokenu urządzenie nie zwraca).
  Linki otwiera kanał natywny `pl.grekot.homeautomation/links` (MainActivity.kt, AppDelegate.swift) - bez wtyczki.
  Starszy firmware bez `notify` w Config - komunikat o aktualizacji;
- identyfikator, typ, czas pracy, mój dostęp.

Administracja (chmura, WiFi, OTA, telefony) wymaga poziomu `config` i połączenia w sieci domowej.

Termostat ma do tego harmonogram i własne ustawienia, w tym **ochronę przed zamarzaniem** (`frost`, pkt 6):
najniższa temperatura pilnowana zawsze, także przy OFF (0 = wył., 4-12 °C), i grzanie cykliczne przy awarii czujnika
(0 albo 5-20 min/h, tylko w mróz). Ekran termostatu pokazuje, kiedy ochrona działa (`protect` w State). Światło ma nazwę i zachowanie po zaniku zasilania (`defaultOn`).

Nastawa, komfort i eko termostatu zmieniają się co **0,1 °C** (pkt 7, jak gałka; przytrzymanie +/− powtarza krok);
firmware do 2.1.0 zaokrągla do 0,5 - aplikacja po 3 s bez potwierdzenia pokazuje wartość z termostatu. Termostat
z ekranem WF43 (`fwId` `thermostat-wf43`) ma w ustawieniach (sekcja Ekran) suwaki **Jasność w dzień** (10-100 % co 5,
`screen.brightness`) i **Jasność nocą** (5-50 % co 5, `screen.nightBrightness`) - tylko gdy są w Config. Nie ma czujnika
ruchu ani światła: tryb ekranu `motion` nazywa się tam „Po użyciu” (gałka albo przycisk), a progu ciemności nie widać.

## Aktualizacje firmware (pkt 3e)

Urządzenia → ikona aktualizacji (właściciel; bez konta - każdy z tokenem `config`). Każdą aktualizację zatwierdza
się tutaj.
- **Manifest** `https://ha-firmware.web.app/manifest.json` (`lib/data/firmware_catalog.dart`), ostatnia kopia
  w telefonie na czas bez internetu. Wpisy spoza `https://ha-firmware.web.app/fw/` albo bez SHA-256 są pomijane
  (urządzenie i tak odrzuci je z chmury).
- **Termostat, hub, urządzenia z chmurą**: wersja i wariant z `/api/info` (`fw`, `fwId`) albo z chmury
  (`devices/{id}/info`). „Aktualizuj” → Set `{"firmwareUrl","firmwareSha256"}` lokalnie albo poleceniem z chmury
  (z chmury tylko właściciel). Lokalnie postęp z `GET /api/ota`, potem `/api/info` z nową wersją; z chmury -
  `homes/{h}/devices/{id}/ota` (`running` z procentami, `failed`, `done`, `rolledBack` z `crash`/`boot`; stary wpis
  sprzed polecenia pomijany), a przy starszym firmware nowe `info.fw` (do 10 min). Termostat: ostrzeżenie przed
  zatwierdzeniem, gdy grzeje albo ma awarię czujnika. Obecna wersja poniżej `minVersion` - dwa kroki: najpierw
  `intermediate` z manifestu, po nim lista od nowa i drugie zatwierdzenie (bez `intermediate` - tylko informacja).
- **Węzły huba**: `GET hub/api/updates` (tablica) albo `homes/{h}/devices/{hubId}/updates` (mapa po id),
  `next` = co zainstaluje najbliższe zatwierdzenie (po wersji pośredniej - drugie zatwierdzenie); zaznaczenie
  gotowych (`ready`) i `POST hub/api/updates/apply` (`409` z błędem po id: `unknown|busy|not_ready`) albo Set huba
  `applyUpdates` (błąd po id w `applyUpdates.<id>`); **Sprawdź teraz** - `POST hub/api/updates/check` / Set
  `checkUpdates`. Stany `queued/updating/observing/done/failed` odświeżane co 15 s, dopóki hub coś aktualizuje.
  Węzły z listy huba nie pojawiają się drugi raz wśród urządzeń.
- **W tle** (WorkManager, raz na dobę, domy, których jestem właścicielem): lokalne powiadomienie „Dostępna
  aktualizacja” tylko o wersjach, o których jeszcze nie było (`lib/background/update_check.dart`).
- Atrapy: `fwId` w `/api/info`, Set `firmwareUrl` udaje pobieranie i restart z wersją z nazwy pliku
  (`firmwareSha256Mismatch` - błąd sumy); atrapa huba ma `nodeUpdates`, `/api/updates`, `/api/updates/apply`,
  `applyUpdates` i kolejkę (`advanceUpdates`, `updateStep`, `failUpdateOf`).

## Firebase (chmura)

1. W konsoli: aplikacja Android **`pl.grekot.homeautomation`** w projekcie `zakupy-8ec54` i reguły bazy
   (`homes/`, `users/`, `invites/`) według `docs/firebase/KONFIGURACJA.md` (repozytorium firmware). Pobierz `google-services.json`
   do `homeautomation/phone/android/app/`.
2. `node tools/configure.mjs` przepisze z niego `apiKey`, `appId`, `projectId` i **`databaseURL`**
   (wtyczka Gradle `google-services` nie jest używana).
3. W konsoli: **Authentication → Sign-in method → Anonymous: włącz**. Urządzenia zakładają sobie anonimowe konta.
4. W sieci domowej (właściciel domu): ustawienia urządzenia → **Chmura → Połącz z chmurą** (bez hasła, pkt 8.2):
   - `POST /api/cloud {"apiKey","dbUrl","homeId"}` → `202 linking` (urządzenie zakłada konto);
   - odpytywanie `GET /api/cloud` co 1 s → `binding` z `deviceUid`; aplikacja zapisuje
     `homes/{h}/deviceAccounts/{deviceUid} = deviceId` (i `deviceIndex`);
   - urządzenie widzi przypisanie → `linked`;
   - **Odłącz**: `{"disconnect":true}` i usunięcie wpisu w `deviceAccounts`.

Dane w bazie (pkt 8.1): `homes/{h}/devices/{id}/{info,state,config,describe,lastSeen,lastCommand}` (aplikacja nasłuchuje
tylko tych gałęzi), polecenia `commands/{h}/{id}/{push}` `{"values","ts","by"}`, historia `history/{h}/{id}/{dzień}/{HHMM}`.

### Powiadomienia

Po zalogowaniu zadanie WorkManagera (co ~15 min, gdy jest sieć) czyta `info/name`, `state/sensorFault` i `lastSeen`
każdego urządzenia we wszystkich domach konta. Powiadamia tylko przy przejściu w **awarię czujnika** albo **brak kontaktu**
(`lastSeen` starsze niż 3 min) i chowa powiadomienie, gdy problem minie. Wyłączenie: menu konta → „Powiadomienia o awariach”.

## Wydanie do Sklepu rodzinnego

Tag `homeautomation-vX.Y.Z` uruchamia [release-homeautomation.yml](../../.github/workflows/release-homeautomation.yml)
(wspólny workflow z `grekot/App_storage`). Wynik:
- APK arm64 podpisany wspólnym kluczem trafia do GitHub Release jako `homeautomation.apk`;
- wersja trafia do biblioteki sklepu.

Konfigurację Firebase CI odtwarza z sekretu repozytorium **`FIREBASE_OPTIONS_HOMEAUTOMATION_B64`**:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\TMP\My_GIT\T_rex_3\homeautomation\phone\lib\firebase_options.dart")) | Set-Clipboard
```

Do grup przypisuje administrator (w folderze `App_storage`):

```bash
sklep przypisz homeautomation --grupa Rodzina
```

Lokalnie [`build_apk.cmd`](build_apk.cmd) buduje `build\app\outputs\flutter-apk\app-arm64-v8a-release.apk`.
Podpisuje go kluczem z `android/key.properties` (poza gitem).

## Wersja na komputer (Windows)

Ten sam kod (`windows/`, `lib/platform.dart`).
- **W domu:** sieć lokalna, tylko połączenia wychodzące. Zapora komputera może blokować wykrywanie mDNS, wtedy zostaje adres ręcznie albo hub.
- **W pracy:** sama chmura.

Logowanie:
- to samo konto e-mail/hasło co w telefonie, uprawnienia z `access` domu;
- każdy komputer paruje się z urządzeniami osobno („Urządzenie już działa w sieci domowej”: kod z ekranu albo PoP) i dostaje własny token (nazwa „Komputer <nazwa komputera>”).

Na komputerze nie ma (`canSetUpDevices`, `hasPhoneLocation`):
- dodawania nowych urządzeń (Bluetooth, SoftAP, kod QR aparatem), czujnika WiFi, zmiany sieci WiFi urządzenia;
- „Wyślij token do komputera”, położenia „Z telefonu”;
- powiadomień i zdjęć w tle (WorkManager), widżetów ekranu i szybkich kafli.

Obsługa myszy i klawiatury:
- przeciąganie myszą przewija i zmienia pulpit;
- prawy przycisk na kafelku = przytrzymanie (timery, menu);
- skróty: Ctrl+1…9 - pulpit, Ctrl+Tab / Ctrl+Shift+Tab - następny / poprzedni, F5 - odśwież, Esc - wstecz (także okna i menu).

Szerokie okno (od 900 px, `wide_layout.dart`):
- sekcje pulpitu w 2–4 kolumnach, każda do najniższej;
- edycja pulpitu w jednej kolumnie do 600 px, bo układ kafelków jest wspólny z telefonem;
- „Urządzenia” od 1000 px: lista (460 px) i szczegóły obok, z własnym stosem ekranów (`DeviceDetailsScope`, zagnieżdżony `Navigator`); Esc zamyka najpierw szczegóły.

Okno ma najmniej 380 × 520 px (`WM_GETMINMAXINFO` w runnerze), ikona `app_icon.ico` jest z ikony aplikacji (`web/icons/Icon-512.png`).

Linki (ntfy, strony) otwiera kanał `links` w `windows/runner/flutter_window.cpp`: tylko `http(s)://` i `ntfy://`.

Wydanie i aktualizacja:
- wydanie: plik `homeautomation-windows.zip` w GitHub Release tagu `homeautomation-vX.Y.Z`, z runtime VC++ obok exe;
- instalacja: rozpakować np. do `%LOCALAPPDATA%\Programs\HomeAutomation` i uruchomić `homeautomation.exe`;
- aktualizacja: kompilacja z `--dart-define=APP_VERSION=X.Y.Z` przy starcie sprawdza wydania (`lib/data/app_update.dart`) i pokazuje baner „Pobierz”; kompilacja lokalna (bez `APP_VERSION`) nie sprawdza.

Budowanie lokalnie: `flutter build windows --release` (wynik w `build\windows\x64\runner\Release`).
- Wymaga Visual Studio 2022 **17.14+** (MSVC 14.44) z „Desktop development with C++”.
- Firebase C++ SDK 14.1.0 z FlutterFire na starszym MSVC kończy się błędem linkera (`__std_find_first_of_trivial_pos_1`, `_Avx2WmemEnabled`).

## Strona WWW

Osobne wejście `lib/main_web.dart` (`lib/web/`): cała aplikacja w przeglądarce, z menu po lewej (`site_shell.dart`; na wąskim
ekranie wysuwane). Ekrany są te same co w telefonie. Witryna: `homeautomation-automatyki` (Firebase Hosting).

Podgląd na tym komputerze (serwer słucha tylko na `localhost:8787`; `--port`, `--no-build`):

```bash
node tools/www.mjs --demo                                # wymyślony dom, bez konta
node tools/www.mjs --config <ścieżka>/firebase_options.dart   # prawdziwe konto i prawdziwy dom
```

`--config` podmienia `lib/firebase_options.dart` tylko na czas budowy. Podgląd (`tool/web_demo/`) to osobne wejście, którego
zwykła budowa nie zawiera. Duży dom (`demo_house.dart`) stoi na atrapach z `tool/fake`; adres przyjmuje `?ekran=devices|hub|…`,
a `?hub=ok|offline|old|picky|mute|confirms|late` włącza mały dom ze stanami huba przy automatykach
(`?sonoffs=old`: hub bez dodawania z konta).

- **Nagłówki** (`firebase.json`): strony nie da się osadzić w obcej, a skrypty i połączenia mają zamkniętą listę adresów
  (CSP). `tools/www.mjs` wysyła te same. Po aktualizacji Firebase trzeba wpisać nowe skróty skryptów - pilnuje tego
  `test/web/hosting_headers_test.dart`. Nowy adres, z którego strona ma coś pobierać, dopisać do `connect-src`.
- **Tylko chmura**: strona nie szuka urządzeń w sieci i nie zna ich tokenów. Zwykłe zmiany idą jak z telefonu poza domem,
  a granic pilnują reguły bazy.
- **Wywołania huba** (API.md pkt 11a, od hub 0.3.66; `lib/data/hub_tunnel.dart`, `sealed_box.dart`): właściciel domu woła przez
  bazę lokalne API huba i jego węzłów, a całe wywołanie i odpowiedź są zaszyfrowane do klucza huba. Dzięki temu działają
  poza domem urządzenia huba, telefony, WiFi, diagnostyka, ntfy i próba automatyk - na stronie i w telefonie
  (`DeviceController.adminApi`). Nowy klucz huba trzeba potwierdzić na jego ekranie, tam jest też wyłącznik.
  Telefony, WiFi i odtworzenie kopii mają drugi, domyślnie wyłączony (`sensitive`); włącza się go tylko w domu.
- **Osłona** (`SealedStore`): strona nie wyśle zwykłym poleceniem jawnego hasła, tokenu ani klucza - takie polecenie
  leży w bazie do odczytu.
- **Tylko w telefonie albo w domu**: dodanie nowego urządzenia (Bluetooth, sieć `HA_*`, kod), przypisanie własnego węzła do huba,
  wgranie pliku firmware, zmiana sieci WiFi, nowy token telefonu, rejestracja zegarka, zdjęcia na zegary.
- **Sonoffy z konta eWeLink** (dział „Sonoffy”, od hub 0.3.65, kontrakt: `docs/API.md` pkt 11 w repo termostatu): eWeLink nie
  pozwala pytać z przeglądarki (CORS), więc robi to hub. Strona podpisuje zapytanie (`SonoffLogin.signed`) i szyfruje polecenie
  kluczem huba (`hub_seal.dart`); APP SECRET nie opuszcza przeglądarki, a lista wraca bez kluczy urządzeń.
  APPID i APP SECRET są w pamięci karty, na życzenie w `localStorage` (`ewelink_app_*`, kasuje je wylogowanie).
  - Portal eWeLink ma jedno pole adresu powrotu i zajmuje je logowanie w aplikacji (`127.0.0.1:8765`), dlatego użytkownik
    wkleja adres z paska karty z błędem. Kod żyje 30 s, więc przed logowaniem strona sprawdza, czy hub jest gotowy.
  - Światło przełącza w tym dziale wyłącznie `WebSonoffs.setChannel`, po kliknięciu przełącznika.
- **Potwierdzenia z huba** (od hub 0.3.63; `lib/models/rule_status.dart`, `lib/data/rule_acks.dart`): hub zapisuje
  w `devices/{hub}/rules`, którą wersję każdej automatyki i sceny ma i czy ją wykonuje. Strona, lista automatyk poza
  domem i lista scen mówią „hub przyjął” albo podają powód (miejsce i co jest nie tak), także przy samej regule.
  Po 25 s bez odpowiedzi: „hub jeszcze nie potwierdził”, a nasłuch trwa dalej. Zapis jest ważny tylko dla tej samej
  wersji firmware co `info/fw`; bez niego zostają komunikaty z następnego punktu.
- **Po zapisie, starszy hub**: strona mówi, co wiadomo (`WebAutomations`), bo hub nie potwierdza pojedynczej reguły.
  Zna jednak liczbę włączonych reguł, które hub wykonuje (`automations` w State), i wpis `unreadable` w dzienniku:
  - liczba zmieniła się zgodnie z zapisem → „hub ma już zmiany”; jest mniejsza niż w bazie → „hub nie wykonuje”;
  - zmiana istniejącej reguły nie zmienia liczby → strona mówi, że hub tego nie potwierdza;
  - hub offline albo milczy → „zapisane w chmurze”, hub pobierze później.
- **Nowe bloki** z `blocks` w State huba (chmura); bez nich tylko podstawowe i informacja nad listą.
- **Równoczesna edycja**: przed zapisem strona sprawdza `updatedAt` w bazie. Gdy regułę zmieniono albo usunięto gdzie
  indziej, nic nie zapisuje i ostrzega; drugi „Zapisz” świadomie zastępuje tamtą wersję. Aplikacja na telefonie
  i komputerze robi tak samo (`DocVersions`), w domu pytając hub (`GET /api/automations/{id}`), a przy scenach zawsze
  bazę (puzle i formularz). Szkic pamięta wersję, z której powstał. Odczyt i zapis to dwa kroki, więc zmiana dokładnie
  pomiędzy nimi przejdzie niezauważona.
- **W przeglądarce** zostaje sesja Firebase, szkice, bloki odłożone na bok, wybrany dom, kopia pulpitów i ikony urządzeń;
  wylogowanie kasuje wszystko (o szkice i bloki na boku pyta) oprócz kluczy publicznych hubów, po których strona pozna podmianę.
  Silnik Fluttera, biblioteki Firebase i czcionki przeglądarka pobiera z serwerów Google.
- **Hosting** (przygotowany, nieuruchomiony): `firebase.json` i `.firebaserc`, projekt `zakupy-8ec54`, proponowana
  strona `homeautomation-automatyki`, `Cache-Control: no-cache`. Pierwsze wejście to ok. 1,1 MB z hostingu, następne
  kilka kB do czasu nowej wersji.

## Atrapy urządzeń (bez sprzętu)

`tool/fake_device.dart` uruchamia serwer zgodny z kontraktem v2.
- **Wspólne endpointy** (`tool/fake/fake_device.dart`):
  - `/api/info` z `type` i `api: 2` (opcjonalnie `prov`, `pair`, `cloud`, `channels`);
  - parowanie kodem (`403 bad_code`, `409 not_pairing`, `429 locked` przez 60 s po 3 złych kodach); z `--pop` kodem jest PoP;
  - `/api/state|config|set` (`400` z `errors` + stan, `503 busy`) i `/ws`;
  - `/api/wifi/reset`: po 1 s zamyka połączenia (BLE nie ma);
  - `/api/cloud` (bez prawdziwego Firebase: `linking` → `binding` → `linked`, `apiKey` `zly` = błąd) i `/api/ota`
    (obraz od `0xE9`).
- **mDNS** `_homeauto._tcp` z TXT `id`, `type`, `api`, `fw` (i `prov=softap`, `ch=N`).
- **Typy**:
  - `thermostat` (`fake_thermostat_server.dart`): temperatura, grzanie z histerezą, AUTO wg harmonogramu, walidacja jak w firmware;
  - `switch` / `dimmer` (`fake_light.dart`): `on`, `level`, `toggle`, `name`, `defaultOn`; z `--channels N`
    przełącznik wielokanałowy jak `switch4` 1.4 (`on1..N`, `ch1..N`, wejścia `in1..M` / `input1..M`, domyślnie
    M = 2N): wyłączanie po czasie z odliczaniem, impulsy, minimalna przerwa, długie naciśnięcie, czujka ruchu,
    kilka kanałów na wejście, NC, liczniki, `identify`, diody, progi i czujnik temperatury (31,4 °C).

```bash
cd homeautomation/phone
dart run tool/fake_device.dart                                  # termostat, port 8080
dart run tool/fake_device.dart --type dimmer --port 8081        # ściemniacz swiatlo-0c4f21
dart run tool/fake_device.dart --type switch --port 8082 --id swiatlo-000002 --name Korytarz
dart run tool/fake_device.dart --type switch --channels 4 --prov softap --pop ab12cd34 --no-cloud --port 8083   # jak switch4
```

Klawisze (Enter po każdym):
- termostat: `k`/`j` gałka ±0,1 °C, `f` awaria czujnika (`--wf43`: wariant z ekranem WF43, jasność ekranu
  w Config);
- światło: `w` przycisk na ścianie, `w1`…`w8` wejście węzła wielokanałowego, `l1`…`l8` długie naciśnięcie,
  `x1`…`x8` usterka wejścia, `h65` temperatura w obudowie (np. ponad próg ostrzeżenia / wyłączenia);
- zawsze: `b` zajęty, `p` kod parowania, `s` stan, `t` token, `q` koniec.

Jak się połączyć:

| Skąd | Adres |
|---|---|
| Telefon w tej samej sieci Wi-Fi | mDNS albo `IP-komputera:8080` |
| Emulator Androida | `10.0.2.2:8080` |
| Firmware w Wokwi | `10.0.2.2:8180` z emulatora (pkt 1a) |

Konfiguracji Bluetooth atrapa nie udaje. Ten przepływ testuje `test/support/fake_prov_device.dart`.

## Testy

```bash
flutter test
```

- `provisioning_test.dart`:
  - AES-CTR na wektorach NIST SP 800-38A, z przeniesieniem przez 128 bitów;
  - cała sesja security 1 porównana z referencją z OpenSSL (Node) na kluczach z RFC 7748;
  - zły PoP, `ha-pair`, skan sieci, zapis sieci, `connected`/`auth_error`/`ap_not_found`.
- `home_v2_test.dart`:
  - typy urządzeń, światło na atrapie (wł./wył., jasność, błąd pola, przycisk na żywo), `/api/wifi/reset`;
  - pokoje: układ, przenoszenie, kolejność, zapis w `homes/{h}/rooms`.
- `dashboard_model_test.dart`: pola 13.1, nieznane pola i widok bez zmian, rozmiary siatki 4, sekcje, układanie.
- `dashboard_tiles_test.dart`: kafelki pulpitu - ikona przełącza od razu, kolor wg stanu, arkusz szczegółów, wszystkie
  wyjścia węzła, stan wejścia z usterką, termostat z plakietką, każdy rodzaj w kafelku 1×1 bez przepełnień.
- `firmware_test.dart` / `updates_device_test.dart`: aktualizacje firmware - wersje, manifest, katalog z kopią,
  sprawdzanie w tle, ekran (ostrzeżenie, postęp, węzły huba) i na atrapach: Set `firmwareUrl` z postępem
  i restartem, zła suma, kolejka huba.
- `notify_test.dart` / `notify_device_test.dart`: powiadomienia ntfy - model, ekran (włączenie, próbne, subskrypcja
  z zapasową stroną, nowy temat, starszy firmware) i Set `notify` na atrapie (błędy pól, poziom `config`).
- `watch_account_test.dart`: konto zegarka - dołączenie z `control`, sprzątnięty kod, kopia pulpitu, powtórka,
  e-mail głównego konta i złe hasło, ekran.
- `watch_test.dart`: układ kafelków zegarka porównany z `watch/utils/layout.js` (okrągły 480 i 466, prostokątny),
  JSON i zapis pulpitu zegarka, ekran „Zegarek” (model z listy, kafelek, zapis).
- `softap_switch_test.dart`: SoftAP przez HTTP na serwerze z atrapą provisioningu (ciasteczko sesji, cały przebieg),
  węzeł `switch4` na atrapie (`/api/info`, parowanie kodem PoP → `control`, kanały, wejścia, błędy pól, poziomy;
  1.4: Config i `describe`, odliczanie, impuls, minimalna przerwa, długie naciśnięcie, liczniki, przegrzanie);
  `softap_ui_test.dart`: kreator „Urządzenie bez Bluetootha”.
- `hub_test.dart`: API huba na atrapie (wykrywanie, dodawanie, sterowanie, `202 pending`, Tuya, automatyki i sceny
  z `updatedAt`, błędna reguła, dziennik, czas), automatyki w domu i przez chmurę (`reload`), przypisanie węzła,
  powiadomienia; `automations_ui_test.dart`: formularz automatyki (słońce → powiadomienie, odrzucona reguła).
- `blocks/`: edytor z puzli - otwórz i zapisz bez zmian (także wspólne przykłady huba i aplikacji
  `support/automatyzacje-przyklady.json`), sygnały, układ, półka, próba (także przez hub), wybór urządzenia, szkice, kilka stosów, timer, dotyk, przeciąganie palcem i myszą, skróty;
  zrzuty: `flutter test test/blocks/block_shots_test.dart --dart-define=SHOTS=<katalog>`.
- `web/`: strona WWW - wszystkie ekrany na dużym zmyślonym domu, Sonoffy (szyfrowanie wg wektora z kontraktu, nic nie przełączone), obsługa węzła przez hub, komunikaty po zapisie na atrapie huba (przyjął, pominął, offline, milczy),
  równoczesna edycja, ekrany, wylogowanie.
- `pc_token_test.dart`: kod komputera i wysyłka tokenów na atrapę `pair_pc.py` (403, 410).
- `homes_test.dart`: dom, zaproszenie, dołączenie jedną operacją (klucze jak w regułach), wygasły kod, wyjście z domu,
  `deviceIndex` (właściciel / domownik), zmiana i odebranie uprawnień; `_all` i wyjątki; `describe` (klucze z kropką, Set); pulpity (JSON z kontraktu, chmura + kopia
  lokalna, preferencje); historia do wykresu.
- `ui_v2_test.dart`: kreator Bluetooth od skanu do „Gotowe” na atrapie urządzenia; ekran przełącznika 4-kanałowego
  (kanał z `describe`, ustawienia kanału i wejścia); zakładka „Urządzenia” (kafelki,
  przełącznik, nowy pokój, przeniesienie); pulpit (startowy z urządzeń, sterowanie z widżetów, widżet w 3 krokach,
  scena).
- `local_connection_test.dart`: parowanie (własny token, `idToken` → `view` → poziom z `/api/me`), tokeny `view`
  i `config` (`forbidden`, `/api/clients` GET/PATCH/POST/DELETE, `describe`), OTA, chmura `/api/cloud` (konto
  urządzenia: linking → binding → linked), ochrona przed zamarzaniem, stan na żywo, set przez WS i HTTP,
  wybór drogi.
- `route_refresh_test.dart`: powrót z tła - nowa droga w tle, stary stan na ekranie do przełączenia, chmura
  zamiast działającej chmury bez zmian.
- `cloud_connection_test.dart`: chmura na RTDB w pamięci (`homes/{h}/devices`, `commands/{h}/{id}` z `by`), offline,
  lista z typami.
- `home_widgets_test.dart`: widżety na ekranie telefonu - JSON konfiguracji, kratki ze stanu, stan na żywo, łączenie tylko
  z potrzebnymi urządzeniami, dotknięcia (kanał, wszystkie, impuls, scena przez huba), błąd, pauza, wylogowanie, ekran wyboru.
  Część Androida (`HomeWidgets.kt`, `LiveWidgetService.kt`) nie ma testów automatycznych.
- `alerts_test.dart`, `models_test.dart`, `schedule_test.dart`, `widget_test.dart` (termostat, ustawienia, OTA).

## Struktura

```
lib/
  main.dart, app.dart          start, Firebase, AuthGate (LoginScreen z `wspolne`) → HomeGate, motyw, lokalizacja
  services.dart                zależności: magazyn, mDNS, ConnectionManager, parowanie, chmura, BLE, pokoje, pulpity
  models/                      czysty Dart (używa go też atrapa)
    device_type.dart           typy z pkt 0 + DeviceCodec (State/Config danego typu)
    thermostat_*.dart, set_values.dart, schedule.dart   termostat (pkt 5-7)
    light.dart                 switch / dimmer (pkt 10)
    room.dart                  pokoje i ich układ (czyste funkcje)
    home.dart                  poziomy dostępu, dom, domownik, uprawnienia (`_all`), zaproszenie
    describe.dart              punkty danych (pkt 14)
    dashboard.dart             pulpity, widżety, preferencje (pkt 13)
    scene.dart                 sceny i ich akcje
    watch.dart                 zegarki, pulpit zegarka i jego układ (pkt 13a, port layout.js)
    device_info.dart           /api/info
  data/
    thermostat_connection.dart DeviceConnection<S, C> (alias ThermostatConnection), ConnectionKind, LinkStatus
    local_connection.dart      HTTP (Bearer) + WebSocket /ws?token=, ponawianie, ack z timeoutem → HTTP
    cloud_connection.dart      RTDB homes/{h}/devices/{id}: state/config na żywo, commands (by) → lastCommand
    connection_manager.dart    wybór drogi: ostatni IP (1 s) → mDNS → chmura
    local_api.dart             klient HTTP (info, pair, me, describe, clients, state/config/set, wifi/reset, cloud, ota)
    discovery.dart             mDNS _homeauto._tcp (pakiet nsd)
    room_store.dart            pokoje: chmura z kontem, lokalnie bez
    home_repository.dart       domy, domownicy, zaproszenia, uprawnienia
    dashboard_store.dart       pulpity: chmura (z kopią lokalną) albo telefon
    history.dart               historia do wykresów
    scene_store.dart           sceny: chmura (z kopią lokalną) albo telefon
    watch_store.dart           zegarki i pulpity zegarka
    cloud_store.dart, cloud_access.dart, device_store.dart, pairing.dart, local_endpoint.dart, errors.dart
  provisioning/                Bluetooth: protobuf, messages (ESP .proto), aes_ctr_stream, security1,
                               provisioner (przepływ), ble_transport (flutter_blue_plus + backend),
                               softap_transport (HTTP w sieci HA_*, łączenie z siecią przez kanał natywny)
  controllers/                 DeviceController (wspólny, poziom dostępu) → ThermostatController, LightController;
                               DeviceHub (urządzenia domu), HomeSession (bieżący dom), field_errors
  blocks/                      edytor automatyki z puzli: block_model (reguła ↔ bloki, czysty Dart),
                               block_automation (kilka stosów = grupa reguł), block_catalog
                               (urządzenia do wyboru), block_text, block_layout (kształty), block_shelf, block_trial,
                               block_drafts, block_sheets (wybór wartości), block_places (wybór urządzenia),
                               block_editor_screen
  background/                  alarmy (alerts.dart) i WorkManager (alert_worker.dart)
  home_widgets/                widżety na ekranie Androida: widget_cells (stan → kratki), widget_runtime (połączenia,
                               dotknięcia), widget_service (silnik usługi), widget_config (ekran wyboru)
  ui/                          main_screen (HomeGate, zakładki), onboarding_screen, account_menu,
                               dashboard_screen, dashboard_tiles, widget_editor, members_screen, devices_tab,
                               device_tiles, generic_device_screen, point_controls, phones_screen,
                               add_device_screen, ble_setup_screen, pairing_screen, thermostat_screen,
                               schedule_screen, settings_screen, device_admin_section, cloud_link_screen,
                               firmware_screen, watch_screen, widgets
tools/configure.mjs            google-services.json → lib/firebase_options.dart
tool/fake_device.dart          atrapa (CLI); tool/fake/: baza, termostat, światło, mDNS
```

## Bezpieczeństwo

- **Token** (64 hex) leży w `flutter_secure_storage` (Android Keystore / iOS Keychain). `android:allowBackup="false"`.
- **Bluetooth**: przez BLE idą tylko dane szyfrowane sesją z kluczem z PoP, także token z `ha-pair` i hasło WiFi.
  Hasła WiFi aplikacja nie zapisuje.
- **Cleartext HTTP** tylko w sieci lokalnej. `LocalApi` odmawia połączenia z adresem publicznym (`isLocalNetworkHost()`),
  bo `dart:io` nie stosuje `network_security_config`.
- **Baza**: dostęp według domu i `access` (`docs/firebase/database.rules.json`); aplikacja tylko ukrywa
  niedozwolone elementy, uprawnień pilnują reguły i urządzenie.
- **Tokeny telefonów**: każdy telefon ma własny token z poziomem; zgubiony telefon usuwa się w „Telefony”.
- **Uprawnienia Androida**: `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_CONNECT`; na Androidzie 11 i starszych
  lokalizacja do skanu BLE.
- **iOS** (`Info.plist`): `NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription`, `NSBonjourServices`
  (`_homeauto._tcp`).

## Problemy

- **Gradle: `Unable to establish loopback connection`** (Windows, JDK 17):
  `$env:JAVA_TOOL_OPTIONS='-Djdk.net.unixdomain.tmpdir=C:\TMP\jtmp'` (katalog musi istnieć).
- **Nie widać urządzenia przez Bluetooth**:
  - urządzenie musi być w trybie konfiguracji (na ekranie DODAJ W APLIKACJI);
  - Bluetooth w telefonie musi być włączony;
  - na Androidzie 11 i starszych potrzebna jest też lokalizacja.
- **Nie widać urządzenia w sieci**:
  - ta sama sieć (nie gościnna);
  - router nie może blokować multicastu;
  - zawsze można wpisać adres ręcznie.
