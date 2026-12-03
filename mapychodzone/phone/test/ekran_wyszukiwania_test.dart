import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';
import 'package:mapychodzone/mapa/wyszukiwanie.dart';
import 'package:mapychodzone/ui/ekran_wyszukiwania.dart';

void main() {
  final gorce = PunktyNazwane(const [ObiektNaMapie('szczyt', 'Turbacz', 20.11138, 49.54282, 1310, ranga: 1)]);
  final europa = PunktyNazwane.zTsv(
    's\tSlemenova špica\t\t1911\t4\t13.7265\t46.4460\n'
    's\tTurbacz\t\t1310\t1\t20.1114\t49.5428\n'
    't\tZakopane\t\t838\t2\t19.950\t49.299\n'
    'v\tŠtrbské Pleso\t\t\t3\t20.063\t49.120\n',
  );

  Future<Znaleziony?> otworz(WidgetTester t, {Future<PunktyNazwane?>? e}) async {
    Znaleziony? wybrany;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => wybrany = await Navigator.of(context).push<Znaleziony>(
              MaterialPageRoute(
                builder: (_) => EkranWyszukiwania(
                  biezacy: 'wyspowy-gorce',
                  punktyBiezace: gorce,
                  nazwyRegionow: const {'wyspowy-gorce': 'Gorce'},
                  pozostale: Future.value(const {}),
                  europa: e,
                ),
              ),
            ),
            child: const Text('szukaj'),
          ),
        ),
      ),
    );
    await t.tap(find.text('szukaj'));
    await t.pumpAndSettle();
    return wybrany;
  }

  testWidgets('szczyt spoza regionów z indeksu Europy, po chwili bez pisania', (t) async {
    await otworz(t, e: Future.value(europa));
    expect(find.textContaining('w całej Europie'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'slemenova');
    await t.pump();
    expect(find.text('Slemenova špica'), findsNothing); // Europa dopiero po zwłoce
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Slemenova špica'), findsOneWidget);
    expect(find.text('Szczyt · 1911 m · poza regionami'), findsOneWidget);
    // Turbacz z regionu od razu i raz, mimo że jest też w Europie
    await t.enterText(find.byType(TextField), 'turbacz');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Turbacz'), findsOneWidget);
    expect(find.text('Szczyt · 1310 m'), findsOneWidget);
  });

  testWidgets('miejscowości z indeksu Europy: podpis z rodzajem, wybór zwraca miejscowość', (t) async {
    await otworz(t, e: Future.value(europa));
    await t.enterText(find.byType(TextField), 'strbske');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Wieś · poza regionami'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'zakopane');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Miasto · 838 m · poza regionami'), findsOneWidget);
    expect(find.byIcon(Icons.location_city), findsOneWidget);
  });

  testWidgets('bez indeksu Europy (błąd pobrania, np. bez sieci: ekran mapy daje null) szuka w regionach', (t) async {
    await otworz(t, e: Future.value(null));
    expect(find.textContaining('regionach: 1'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'slemenova');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Nic nie znaleziono'), findsOneWidget);
  });
}
