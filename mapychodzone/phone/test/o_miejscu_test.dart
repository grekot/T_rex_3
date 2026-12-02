import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/o_miejscu.dart';

void main() {
  test('artykuł: tylko o tytule równym nazwie, także z dopiskiem w nawiasie', () {
    final j = {
      'query': {
        'pages': [
          {
            'title': 'Schronisko PTTK na Turbaczu',
            'extract': 'Schronisko…',
            'coordinates': [
              {'lat': 49.5436, 'lon': 20.1182},
            ],
          },
          {
            'title': 'Turbacz (miejscowość)',
            'extract': 'Osada…',
            'coordinates': [
              {'lat': 49.5436, 'lon': 20.1186},
            ],
          },
          {
            'title': 'Turbacz',
            'extract': 'Turbacz – najwyższy szczyt Gorców.',
            'coordinates': [
              {'lat': 49.5429, 'lon': 20.1116},
            ],
          },
        ],
      },
    };
    final a = wybierzArtykul(j, ['Turbacz'], 49.5431, 20.1114, jezyk: 'pl')!;
    expect(a.tytul, 'Turbacz');
    expect(a.opis, startsWith('Turbacz – najwyższy'));

    final b = wybierzArtykul(
      {
        'query': {
          'pages': [
            {'title': 'Lysá hora (Moravskoslezské Beskydy)', 'extract': 'Lysá hora je…'},
          ],
        },
      },
      ['Łysa Góra', 'Lysá hora'],
      49.546,
      18.447,
      jezyk: 'cs',
    )!;
    expect(b.tytul, 'Lysá hora (Moravskoslezské Beskydy)');

    expect(wybierzArtykul({'query': {'pages': []}}, ['Turbacz'], 0, 0, jezyk: 'pl'), isNull);
    expect(wybierzArtykul({'batchcomplete': true}, ['Turbacz'], 0, 0, jezyk: 'pl'), isNull);
  });

  test('zdjęcia: tylko JPEG, w kolejności odległości, autor bez HTML', () {
    final z = zdjeciaZJson({
      'query': {
        'pages': [
          {
            'title': 'File:Daleko.jpg',
            'index': 2,
            'imageinfo': [
              {'mime': 'image/jpeg', 'thumburl': 'https://u/thumb/a/ab/Daleko.jpg/330px-Daleko.jpg?utm=1'},
            ],
          },
          {
            'title': 'File:Mapa.svg',
            'index': 0,
            'imageinfo': [
              {'mime': 'image/svg+xml', 'thumburl': 'https://u/thumb/Mapa.svg/330px-Mapa.svg.png'},
            ],
          },
          {
            'title': 'File:Turbacz (5).jpg',
            'index': 1,
            'imageinfo': [
              {
                'mime': 'image/jpeg',
                'thumburl': 'https://u/thumb/3/38/Turbacz_(5).jpg/330px-Turbacz_(5).jpg?utm_source=x',
                'extmetadata': {
                  'Artist': {'value': '<a href="//commons.wikimedia.org/wiki/User:J">Jan &amp; Ola</a>'},
                  'LicenseShortName': {'value': 'CC BY-SA 4.0'},
                  'DateTimeOriginal': {'value': '2016-04-10 13:59:06'},
                },
              },
            ],
          },
        ],
      },
    });
    expect(z.map((e) => e.tytul), ['Turbacz (5)', 'Daleko']);
    expect(z.first.autor, 'Jan & Ola');
    expect(z.first.podpis, 'Jan & Ola · CC BY-SA 4.0 · 2016-04-10 · Wikimedia Commons');
    expect(z.first.duze, 'https://u/thumb/3/38/Turbacz_(5).jpg/1280px-Turbacz_(5).jpg');
  });
}
