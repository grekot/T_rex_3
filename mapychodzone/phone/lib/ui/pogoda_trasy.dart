import 'package:flutter/material.dart';

import '../pogoda/open_meteo.dart';
import '../pogoda/ostrzezenia_pogody.dart';
import '../pogoda/prognoza.dart';
import '../pogoda/punkty_pogody.dart';
import '../trasa/plan.dart';
import '../trasa/trasa.dart';
import 'panel_trasy.dart' show nazwaPunktu;

/// Ostatnio wybrany dzień i godzina startu (do końca działania aplikacji): po zmianie trasy
/// okno pogody otwiera się z tym samym wyborem.
DateTime? _ostatniDzien;
TimeOfDay? _ostatniStart;

/// Okno „Pogoda na trasie”: wybór dnia i godziny wyjścia, prognoza z open-meteo dla startu,
/// przystanków, najwyższego punktu i celu o godzinie, o której tam będziesz (czas DIN),
/// ostrzeżenia (burza, silny wiatr, zmrok), wschód i zachód słońca.
Future<void> pokazPogodeTrasy(
  BuildContext context, {
  required Trasa trasa,
  PlanTrasy? plan,
  bool powrot = false,
  OpenMeteo? openMeteo,
}) {
  final punkty = punktyPogody(
    trasa,
    plan: plan,
    powrot: powrot,
    nazwa: plan == null ? null : (i) => nazwaPunktu(plan, i, powrot: powrot),
  );
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (context) => SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: PogodaTrasy(punkty: punkty, openMeteo: openMeteo ?? OpenMeteo()),
    ),
  );
}

/// Zawartość okna pogody (osobny widżet do testów).
class PogodaTrasy extends StatefulWidget {
  const PogodaTrasy({super.key, required this.punkty, required this.openMeteo, this.teraz});

  final List<PunktPogody> punkty;
  final OpenMeteo openMeteo;

  /// „Teraz” do testów; domyślnie zegar telefonu.
  final DateTime? teraz;

  @override
  State<PogodaTrasy> createState() => _PogodaTrasyState();
}

class _PogodaTrasyState extends State<PogodaTrasy> {
  late DateTime _dzien;
  late TimeOfDay _start;
  Future<List<PrognozaMiejsca>>? _prognoza;

  DateTime get _teraz => widget.teraz ?? DateTime.now();
  DateTime get _dzis => DateTime(_teraz.year, _teraz.month, _teraz.day);

  @override
  void initState() {
    super.initState();
    final (dzien, start) = domyslnyStart(_teraz, widget.punkty.isEmpty ? Duration.zero : widget.punkty.last.poCzasie);
    final zapamietany = _ostatniDzien;
    final ostatni = _dzis.add(const Duration(days: dniPrognozy - 1));
    if (zapamietany != null && !zapamietany.isBefore(_dzis) && !zapamietany.isAfter(ostatni)) {
      _dzien = zapamietany;
      _start = _ostatniStart ?? start;
    } else {
      _dzien = dzien;
      _start = start;
    }
    _pobierz();
  }

  void _pobierz() {
    _prognoza = widget.openMeteo.prognoza(widget.punkty, _dzien, teraz: widget.teraz);
  }

  void _zmien({DateTime? dzien, TimeOfDay? start}) {
    setState(() {
      if (dzien != null) _dzien = _ostatniDzien = dzien;
      if (start != null) _start = _ostatniStart = start;
      _ostatniDzien ??= _dzien;
      _ostatniStart ??= _start;
      // inna godzina startu: te same dane (z pamięci), inny dzień: nowe zapytanie
      _pobierz();
    });
  }

  DateTime get _startCzas => DateTime(_dzien.year, _dzien.month, _dzien.day, _start.hour, _start.minute);

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final kolory = Theme.of(context).colorScheme;
    final czas = widget.punkty.isEmpty ? Duration.zero : widget.punkty.last.poCzasie;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(
            children: [
              Icon(Icons.wb_sunny_outlined, color: kolory.primary),
              const SizedBox(width: 8),
              Expanded(child: Text('Pogoda na trasie', style: teksty.titleLarge)),
              ActionChip(
                avatar: const Icon(Icons.schedule, size: 18),
                label: Text('Start ${_start.hour}:${_start.minute.toString().padLeft(2, '0')}'),
                tooltip: 'Zmień godzinę wyjścia',
                onPressed: () async {
                  final wybor = await showTimePicker(
                    context: context,
                    initialTime: _start,
                    helpText: 'Godzina wyjścia',
                    builder: (context, dziecko) =>
                        MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: dziecko!),
                  );
                  if (wybor != null && mounted) _zmien(start: wybor);
                },
              ),
            ],
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (var i = 0; i < dniPrognozy; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(nazwaDnia(_dzis.add(Duration(days: i)), _dzis)),
                    selected: _dzis.add(Duration(days: i)) == _dzien,
                    onSelected: (_) => _zmien(dzien: _dzis.add(Duration(days: i))),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
          child: Text(
            'Czas przejścia według DIN: ${opisCzasu(czas)}, koniec ok. ${godzina(_startCzas.add(czas))}'
            '${_startCzas.add(czas).day != _startCzas.day ? ' następnego dnia' : ''}.'
            '${_dzien.difference(_dzis).inDays >= 5 ? ' Prognoza na tyle dni naprzód jest orientacyjna.' : ''}',
            style: teksty.bodySmall,
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: FutureBuilder<List<PrognozaMiejsca>>(
            future: _prognoza,
            builder: (context, stan) {
              if (stan.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (stan.hasError) return _Blad(blad: stan.error!, onPonow: () => setState(_pobierz));
              return _Prognoza(punkty: widget.punkty, prognozy: stan.data!, start: _startCzas);
            },
          ),
        ),
      ],
    );
  }
}

/// Domyślny dzień i godzina wyjścia: dziś o najbliższej pełnej godzinie (nie wcześniej niż 7:00),
/// jeśli zdążysz wrócić za dnia (od kwietnia do września do 20:00, w pozostałe miesiące do 16:00);
/// inaczej jutro o 8:00.
(DateTime, TimeOfDay) domyslnyStart(DateTime teraz, Duration czas) {
  final dzis = DateTime(teraz.year, teraz.month, teraz.day);
  final godz = teraz.minute == 0 ? teraz.hour : teraz.hour + 1;
  final start = godz < 7 ? 7 : godz;
  final najpozniej = teraz.month >= 4 && teraz.month <= 9 ? 20 : 16;
  if (start < 24 && start * 60 + czas.inMinutes <= najpozniej * 60) return (dzis, TimeOfDay(hour: start, minute: 0));
  return (dzis.add(const Duration(days: 1)), const TimeOfDay(hour: 8, minute: 0));
}

const _dniTygodnia = ['pn', 'wt', 'śr', 'cz', 'pt', 'sb', 'nd'];

/// „Dziś”, „Jutro”, „pt 5.12”.
String nazwaDnia(DateTime dzien, DateTime dzis) {
  final roznica = DateTime.utc(
    dzien.year,
    dzien.month,
    dzien.day,
  ).difference(DateTime.utc(dzis.year, dzis.month, dzis.day)).inDays;
  if (roznica == 0) return 'Dziś';
  if (roznica == 1) return 'Jutro';
  return '${_dniTygodnia[dzien.weekday - 1]} ${dzien.day}.${dzien.month}';
}

/// Ikona pogody wg kodu WMO, w stylu Planu Podróży (ikony „outlined”), z księżycem w nocy.
IconData ikonaPogody(int? kod, {bool dzien = true}) {
  if (kod == null) return Icons.help_outline;
  if (kod <= 1) return dzien ? Icons.wb_sunny_outlined : Icons.nightlight_outlined;
  if (kod <= 3) return Icons.wb_cloudy_outlined;
  if (kod <= 48) return Icons.dehaze;
  if (kod <= 67) return Icons.water_drop_outlined;
  if (kod <= 77) return Icons.ac_unit;
  if (kod <= 82) return Icons.umbrella_outlined;
  if (kod <= 86) return Icons.grain;
  return Icons.thunderstorm_outlined;
}

Color _kolorPogody(int? kod, ColorScheme kolory) {
  if (kod == null) return kolory.onSurfaceVariant;
  if (kod <= 1) return const Color(0xFFF9A825);
  if (kod <= 48) return kolory.onSurfaceVariant;
  if (kod <= 67 || (kod >= 80 && kod <= 82)) return const Color(0xFF1E88E5);
  if (kod <= 86) return const Color(0xFF4FC3F7);
  return const Color(0xFF8E24AA);
}

/// „-3°”, z prawdziwym minusem.
String stopnie(double t) {
  final r = t.round();
  return r < 0 ? '−${-r}°' : '$r°';
}

String _liczba(double v, {int miejsca = 1}) => v.toStringAsFixed(miejsca).replaceAll('.', ',');

String _widzialnosc(double m) => m >= 10000
    ? '${(m / 1000).round()} km'
    : m >= 1000
    ? '${_liczba(m / 1000)} km'
    : '${(m / 10).round() * 10} m';

class _Prognoza extends StatelessWidget {
  const _Prognoza({required this.punkty, required this.prognozy, required this.start});

  final List<PunktPogody> punkty;
  final List<PrognozaMiejsca> prognozy;
  final DateTime start;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final kolory = Theme.of(context).colorScheme;
    final ostrzezenia = ostrzezeniaPogody(punkty: punkty, prognozy: prognozy, start: start);
    final slonce = prognozy.isEmpty ? null : prognozy.first.slonceW(start);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        if (slonce != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                const Icon(Icons.wb_twilight, size: 20, color: Color(0xFFF57C00)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Wschód ${godzina(slonce.wschod)} · zachód ${godzina(slonce.zachod)}',
                    style: teksty.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        for (final o in ostrzezenia)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: kolory.errorContainer, borderRadius: BorderRadius.circular(12)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(switch (o.rodzaj) {
                  RodzajOstrzezenia.burza => Icons.thunderstorm,
                  RodzajOstrzezenia.wiatr => Icons.air,
                  RodzajOstrzezenia.zmrok => Icons.nights_stay,
                }, color: kolory.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(o.tekst, style: TextStyle(color: kolory.onErrorContainer)),
                ),
              ],
            ),
          ),
        for (var i = 0; i < punkty.length; i++)
          _KartaPunktu(punkt: punkty[i], czas: start.add(punkty[i].poCzasie), prognoza: prognozy[i]),
        const SizedBox(height: 8),
        Text(
          'Prognoza: Open-Meteo.com (CC BY 4.0), dla wysokości punktu na trasie. Godziny w punktach '
          'według czasu przejścia DIN, bez postojów.',
          style: teksty.bodySmall?.copyWith(color: kolory.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _KartaPunktu extends StatelessWidget {
  const _KartaPunktu({required this.punkt, required this.czas, required this.prognoza});

  final PunktPogody punkt;
  final DateTime czas;
  final PrognozaMiejsca prognoza;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final kolory = Theme.of(context).colorScheme;
    final g = prognoza.oGodzinie(czas);
    final p = punkt;
    final (ikonaRoli, kolorRoli) = switch (p.rola) {
      RolaPunktu.start => (Icons.trip_origin, const Color(0xFF2E7D32)),
      RolaPunktu.cel => (Icons.place, const Color(0xFFC62828)),
      RolaPunktu.powrot => (Icons.home_outlined, const Color(0xFF2E7D32)),
      RolaPunktu.przystanek => (Icons.flag_outlined, const Color(0xFFD81B60)),
      RolaPunktu.najwyzej => (Icons.landscape_outlined, const Color(0xFF6D4C41)),
      RolaPunktu.naTrasie => (Icons.more_horiz, kolory.onSurfaceVariant),
    };
    final wysokosc = p.wysokosc ?? prognoza.wysokosc;
    final opis = [
      if (wysokosc != null) '${wysokosc.round()} m n.p.m.',
      if (p.odStartu > 0) 'km ${_liczba(p.odStartu / 1000)}',
      if (p.najwyzej && p.rola != RolaPunktu.najwyzej) 'najwyższy punkt',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(ikonaRoli, size: 18, color: kolorRoli),
                const SizedBox(width: 6),
                Text(godzina(czas), style: teksty.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(p.nazwa, style: teksty.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            if (opis.isNotEmpty) Text(opis, style: teksty.bodySmall?.copyWith(color: kolory.onSurfaceVariant)),
            const SizedBox(height: 6),
            if (g == null)
              Text('Ta godzina jest poza zakresem prognozy.', style: teksty.bodyMedium)
            else ...[
              Row(
                children: [
                  Icon(ikonaPogody(g.kod, dzien: g.dzien ?? true), size: 36, color: _kolorPogody(g.kod, kolory)),
                  const SizedBox(width: 10),
                  if (g.temperatura != null) Text(stopnie(g.temperatura!), style: teksty.headlineSmall),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (g.opis != null) Text(g.opis!, style: teksty.bodyLarge),
                        if (g.odczuwalna != null) Text('odczuwalna ${stopnie(g.odczuwalna!)}', style: teksty.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (g.opad != null || g.szansaOpadu != null)
                    _Cecha(
                      Icons.water_drop_outlined,
                      [
                        if (g.opad != null) '${_liczba(g.opad!)} mm',
                        if (g.szansaOpadu != null) '${g.szansaOpadu}%',
                      ].join(' · '),
                      'Opad w tej godzinie i jego prawdopodobieństwo',
                    ),
                  if (g.wiatr != null)
                    _Cecha(
                      Icons.air,
                      '${g.wiatr!.round()} km/h${g.porywy != null ? ', porywy ${g.porywy!.round()}' : ''}',
                      'Wiatr i porywy',
                      ostrzezenie: (g.porywy ?? 0) >= progPorywow,
                    ),
                  if (g.zachmurzenie != null) _Cecha(Icons.cloud_outlined, '${g.zachmurzenie}%', 'Zachmurzenie'),
                  if (g.widzialnosc != null)
                    _Cecha(
                      Icons.visibility_outlined,
                      _widzialnosc(g.widzialnosc!),
                      'Widzialność',
                      ostrzezenie: g.widzialnosc! < 1000,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Mały chip z jedną wartością (jak chip pogody w Planie Podróży).
class _Cecha extends StatelessWidget {
  const _Cecha(this.ikona, this.tekst, this.opis, {this.ostrzezenie = false});

  final IconData ikona;
  final String tekst;
  final String opis;
  final bool ostrzezenie;

  @override
  Widget build(BuildContext context) {
    final kolory = Theme.of(context).colorScheme;
    final tlo = ostrzezenie ? kolory.errorContainer : kolory.secondaryContainer;
    final kolor = ostrzezenie ? kolory.onErrorContainer : kolory.onSecondaryContainer;
    return Tooltip(
      message: opis,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: tlo, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(ikona, size: 16, color: kolor),
            const SizedBox(width: 5),
            Text(tekst, style: TextStyle(fontSize: 13, color: kolor)),
          ],
        ),
      ),
    );
  }
}

class _Blad extends StatelessWidget {
  const _Blad({required this.blad, required this.onPonow});

  final Object blad;
  final VoidCallback onPonow;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final brakSieci = blad is BrakSieciPogody;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(brakSieci ? Icons.wifi_off : Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text(brakSieci ? 'Brak internetu' : 'Prognoza niedostępna', style: teksty.titleMedium),
            const SizedBox(height: 4),
            Text(
              brakSieci ? 'Prognoza pogody potrzebuje połączenia. Mapa i trasa działają dalej bez sieci.' : '$blad',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onPonow,
              icon: const Icon(Icons.refresh),
              label: const Text('Spróbuj ponownie'),
            ),
          ],
        ),
      ),
    );
  }
}
