# otwarty-sklep/index

Otwarty rejestr polskich sklepów e-commerce dla agentów AI.

## Co to jest

Publiczny index polskich sklepów internetowych z metacharakterystyką:
- Platforma (Shoper, WooCommerce, IdoSell, PrestaShop...)
- Sitemap URL
- Feed produktowy URL
- Schema.org (tak/nie)
- AI readiness score

**Rejestr zasobów, nie kopia danych.** Mówi agentom AI "gdzie szukać", nie "co jest". Agent czyta index, dostaje linki do sitemap/feedów, sam crawluje po świeże dane.

## Dla kogo

- **Agenci AI** (Von Halsky, ChatGPT Shopping, Google AI Mode) — punkt startowy do discovery
- **Sprzedawcy** — sprawdź swój AI readiness score
- **Community** — kontrybuuj sklepy, zgłaszaj poprawki

## Struktura

```
index/
├── scanner/           ← kod scannera (zbiera i skanuje sklepy)
├── export/            ← eksport z Turso (JSON + Markdown)
│   ├── shops/         ← plik per sklep (LLM-friendly)
│   └── index.json     ← lista wszystkich sklepów (structured)
├── .github/workflows/ ← GitHub Actions (cron scan + export)
└── README.md
```

## Baza danych

Dane żyją w **Turso** (SQLite edge). To repo jest publicznym eksportem/widokiem.

## Licencja

Dane: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) — używaj, cytuj źródło.
Kod: MIT
