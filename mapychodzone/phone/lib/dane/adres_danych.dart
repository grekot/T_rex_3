/// Dane map online (katalog, styl, paczki regionów, mapa tła): Cloudflare Worker przed prywatnym
/// bucketem R2 (repozytorium danych: `worker/`, wysyłka plików `narzedzia/r2.mjs`).
///
/// Worker wpuszcza tylko zapytania z tokenem logowania Firebase (`Authorization: Bearer …`),
/// więc mapę online widzi tylko zalogowany użytkownik. Pobrane regiony w telefonie działają bez
/// konta (pobiera się je z GitHub Releases).
///
/// Inny adres (np. testowy Worker): `--dart-define=DANE=https://…/`.
const adresDanych = String.fromEnvironment(
  'DANE',
  defaultValue: 'https://mapychodzone-dane.grzegorz-kotarba.workers.dev/',
);
