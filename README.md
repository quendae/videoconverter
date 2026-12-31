# Qnd Video Converter

Małe okno dla Windows, które zmniejsza duże filmy (np. eksporty z DaVinci Resolve) bez widocznej utraty jakości. Wynik to HEVC 10-bit w MP4, który odtwarza Jellyfin i przyjmuje YouTube.

## Instalacja

Pobierz [QndVideoConverter-Setup.exe](https://github.com/quendae/videoconverter/releases/latest/download/QndVideoConverter-Setup.exe) i uruchom go. Program instaluje się tylko dla Ciebie, bez uprawnień administratora, i dodaje skrót na pulpicie i w menu Start.

- Instalator nie ma płatnego podpisu cyfrowego, więc Windows może pokazać „System Windows ochronił ten komputer”. Wybierz **Więcej informacji → Uruchom mimo to**.
- Aktualizacja: uruchom nowszy instalator.
- Odinstalowanie: Ustawienia → Aplikacje → Qnd Video Converter. Usuwa program i pobrany ffmpeg, filmy zostają.

Bez instalacji: Code → Download ZIP, rozpakuj i uruchom `VideoConverter.cmd`.

## Użycie

1. Otwórz Qnd Video Converter.
2. Dodaj filmy przyciskiem albo przeciągnij je (lub cały folder) na okno.
3. Poczekaj na analizę. Dopiero po niej pojawią się opcje konwersji: trzy poziomy jakości z prognozą rozmiaru.
4. Wybierz jakość i kliknij **Konwertuj**.

Program i instalator uruchamiaj z dysku lokalnego. Dysk sieciowy może odmówić uruchamiania programów („Odmowa dostępu”). Same filmy mogą leżeć na dysku sieciowym.

Nowy plik `nazwa - HEVC.mp4` powstaje obok oryginału. Oryginał nigdy nie jest zmieniany ani usuwany.

## Co robi analiza

- Pokazuje kodek, rozdzielczość i przepływność. Filmy już mocno skompresowane pomija.
- Koduje próbki z 5 miejsc filmu i porównuje je z oryginałem miarą VMAF (0-100).
- Dla każdego poziomu jakości wybiera najmocniejszą kompresję, przy której **najgorsza** próbka trzyma ten poziom: Najlepsza 98, Zalecana 96, Mniejszy plik 93.
- Pokazuje prognozę rozmiaru. To szacunek z 5 sekund filmu, więc wynik może się różnić.

Wykresy: **zielony** to miejsce, które zwolnisz, **żółty** to rozmiar nowego pliku, **niebieski** to jakość VMAF.

## Sprzęt

Program sam sprawdza, co działa: NVIDIA (NVENC), AMD (AMF), Intel (Quick Sync), a na końcu procesor (x265).

Dlaczego nie AV1: Radeon RX 6000 i zintegrowana grafika Intel do 10. generacji nie kodują AV1, a taki Intel nie dekoduje go też sprzętowo, więc serwer Jellyfin musiałby liczyć to procesorem.

## ffmpeg

Przy każdym starcie program sprawdza najnowsze wydanie [GyanD/codexffmpeg](https://github.com/GyanD/codexffmpeg/releases), w razie potrzeby pobiera je do `%LOCALAPPDATA%\VideoConverter` i weryfikuje sumę SHA-256. Bez internetu używa ostatnio pobranej wersji.

## Test i wydanie

```powershell
powershell -ExecutionPolicy Bypass -File test.ps1
powershell -ExecutionPolicy Bypass -File setup\build.ps1
```

Drugie polecenie buduje instalator do folderu `dist`. Wypchnięcie tagu `v1.2.3` buduje go na GitHubie i publikuje w Releases.
