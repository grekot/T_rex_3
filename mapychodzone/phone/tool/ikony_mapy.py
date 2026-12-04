"""Własne ikony mapy dołożone do sprite'a Protomaps (assets/mapa/sprite/light*.json/png).

Użycie (z katalogu phone): python tool/ikony_mapy.py

Sprite „light” z Protomaps (basemaps-assets, sprites/v4) nie ma ikon kościoła, cmentarza, kapliczki,
noclegu ani apteki, a styl z repozytorium danych (narzedzia/styl.mjs, warstwa pois_miejscowe
i cmentarze_wzor) ich używa. Skrypt bierze oryginalny sprite z Protomaps (zapisany w tool/sprite-protomaps,
żeby powtórne uruchomienie nie dokładało ikon drugi raz) i dopisuje
nasze ikony w nowym wierszu pod spodem. Ikony w stylu Protomaps: zaokrąglony kwadrat 19 px
(38 px @2x), jasne wypełnienie, kolorowy obrys i znak w kolorze obrysu.

Rysowane 8 razy większe i zmniejszane (gładkie krawędzie bez osobnej biblioteki SVG).
Starsza aplikacja ze starym sprite'em po prostu nie rysuje tych ikon (napisy zostają).
"""

import json
import os

from PIL import Image, ImageDraw

KATALOG = os.path.join(os.path.dirname(__file__), '..', 'assets', 'mapa', 'sprite')
# oryginał Protomaps poza zasobami aplikacji (nie trafia do APK ani na stronę)
ORYGINAL = os.path.join(os.path.dirname(__file__), 'sprite-protomaps')
SKALA = 8  # rysowanie w powiększeniu, potem zmniejszenie

# kolory w stylu Protomaps: (obrys i znak, wypełnienie)
FIOLET = ('#7d74b8', '#e8e5f6')
ZIELEN = ('#5f8a62', '#e2eee2')
NIEBIESKI = ('#3f86c4', '#e0edf8')
APTEKA = ('#2e9a55', '#e3f4e8')


def kwadrat(d, r, kolory):
    """Tło ikony: zaokrąglony kwadrat w polu 0–38 (jednostki @2x)."""
    obrys, wypelnienie = kolory
    s = SKALA
    d.rounded_rectangle([2 * s, 2 * s, 36 * s, 36 * s], radius=9 * s, fill=wypelnienie, outline=obrys, width=round(2.2 * s))


def wielokat(d, punkty, kolor):
    d.polygon([(x * SKALA, y * SKALA) for x, y in punkty], fill=kolor)


def prostokat(d, x0, y0, x1, y1, kolor):
    d.rectangle([x0 * SKALA, y0 * SKALA, x1 * SKALA, y1 * SKALA], fill=kolor)


def krzyz(d, cx, gora, dol, ramie_y, szer, rozpietosc, kolor):
    prostokat(d, cx - szer / 2, gora, cx + szer / 2, dol, kolor)
    prostokat(d, cx - rozpietosc / 2, ramie_y - szer / 2, cx + rozpietosc / 2, ramie_y + szer / 2, kolor)


def kosciol(d):
    k = FIOLET
    kwadrat(d, 9, k)
    c = k[0]
    krzyz(d, 19, 7, 13.5, 9.5, 1.8, 5.5, c)  # krzyż na wieży
    wielokat(d, [(15.5, 18), (19, 13.5), (22.5, 18)], c)  # hełm wieży
    prostokat(d, 15.5, 18, 22.5, 31, c)  # wieża
    wielokat(d, [(9, 23), (15.5, 19.5), (15.5, 31), (9, 31)], c)  # nawa z lewej
    wielokat(d, [(22.5, 19.5), (29, 23), (29, 31), (22.5, 31)], c)  # nawa z prawej
    d.ellipse([17.2 * SKALA, 24.5 * SKALA, 20.8 * SKALA, 31.5 * SKALA], fill=k[1])  # drzwi


def cmentarz(d):
    k = ZIELEN
    kwadrat(d, 9, k)
    krzyz(d, 19, 8, 30, 14.5, 3.2, 12, k[0])


def kapliczka(d):
    k = FIOLET
    kwadrat(d, 9, k)
    c = k[0]
    krzyz(d, 19, 6.5, 12, 8.6, 1.6, 4.6, c)
    wielokat(d, [(12, 18), (19, 11.5), (26, 18)], c)  # daszek
    prostokat(d, 14, 18, 24, 26, c)  # domek
    d.rounded_rectangle([16.6 * SKALA, 19.5 * SKALA, 21.4 * SKALA, 24.5 * SKALA], radius=2 * SKALA, fill=k[1])  # wnęka
    prostokat(d, 17.5, 26, 20.5, 31.5, c)  # słupek


def krzyz_przydrozny(d):
    k = FIOLET
    kwadrat(d, 9, k)
    krzyz(d, 19, 7.5, 31, 13.5, 2.6, 11, k[0])
    prostokat(d, 15, 29.5, 23, 31.5, k[0])  # podstawa


def nocleg(d):
    k = NIEBIESKI
    kwadrat(d, 9, k)
    c = k[0]
    prostokat(d, 8, 12, 10.5, 28, c)  # wezgłowie
    prostokat(d, 8, 22, 30, 24.5, c)  # rama łóżka
    prostokat(d, 27.5, 22, 30, 28, c)  # nogi z prawej
    d.ellipse([11 * SKALA, 16 * SKALA, 16 * SKALA, 21 * SKALA], fill=c)  # głowa
    d.rounded_rectangle([17 * SKALA, 17 * SKALA, 30 * SKALA, 22 * SKALA], radius=2 * SKALA, fill=c)  # kołdra


def apteka(d):
    k = APTEKA
    kwadrat(d, 9, k)
    prostokat(d, 16, 9.5, 22, 28.5, k[0])
    prostokat(d, 9.5, 16, 28.5, 22, k[0])


IKONY = {
    'kosciol': kosciol,
    'cmentarz': cmentarz,
    'kapliczka': kapliczka,
    'krzyz': krzyz_przydrozny,
    'nocleg': nocleg,
    'apteka': apteka,
}


def ikona(rysuj, rozmiar):
    duza = Image.new('RGBA', (38 * SKALA, 38 * SKALA), (0, 0, 0, 0))
    rysuj(ImageDraw.Draw(duza))
    return duza.resize((rozmiar, rozmiar), Image.LANCZOS)


def wzor_cmentarza(rozmiar):
    """Wzór na obszar cmentarza: małe krzyżyki co pół kafelka, przesunięte w rzędach (jak na mapach)."""
    jednostka = 36  # kafelek wzoru 36 px @2x (18 px @1x)
    duza = Image.new('RGBA', (jednostka * SKALA, jednostka * SKALA), (0, 0, 0, 0))
    d = ImageDraw.Draw(duza)
    kolor = '#6a8a6b'
    for cx, cy in [(9, 9), (27, 27)]:
        krzyz(d, cx, cy - 5, cy + 5, cy - 2, 1.6, 6, kolor)
    return duza.resize((rozmiar, rozmiar), Image.LANCZOS)


def zbuduj(przyrostek, mnoznik):
    oryg = os.path.join(ORYGINAL, f'light{przyrostek}')
    cel = os.path.join(KATALOG, f'light{przyrostek}')
    if not os.path.exists(oryg + '.png'):  # pierwsze uruchomienie: zachowaj oryginał Protomaps
        os.makedirs(ORYGINAL, exist_ok=True)
        os.replace(cel + '.png', oryg + '.png')
        os.replace(cel + '.json', oryg + '.json')
    obraz = Image.open(oryg + '.png').convert('RGBA')
    opis = json.load(open(oryg + '.json', encoding='utf8'))
    rozmiar = 19 * mnoznik
    wzor = wzor_cmentarza(18 * mnoznik)
    nowe = [(n, ikona(f, rozmiar)) for n, f in IKONY.items()] + [('cmentarz_wzor', wzor)]
    y = obraz.height + 2 * mnoznik
    szer = max(obraz.width, sum(i.width + 2 * mnoznik for _, i in nowe))
    wynik = Image.new('RGBA', (szer, y + rozmiar), (0, 0, 0, 0))
    wynik.paste(obraz, (0, 0))
    x = 0
    for nazwa, i in nowe:
        wynik.paste(i, (x, y))
        opis[nazwa] = {'height': i.height, 'pixelRatio': mnoznik, 'width': i.width, 'x': x, 'y': y}
        x += i.width + 2 * mnoznik
    wynik.save(cel + '.png', optimize=True)
    with open(cel + '.json', 'w', encoding='utf8', newline='\n') as f:
        json.dump(opis, f, indent=2, sort_keys=True)
    print(f'{cel}.png: {wynik.size[0]}x{wynik.size[1]}, ikon {len(opis)}')


if __name__ == '__main__':
    zbuduj('', 1)
    zbuduj('@2x', 2)
