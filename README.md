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
├── registry.jsonl     ← otwarty rejestr (1 linia = 1 sklep)
└── README.md
```

Scanner: `github.com/otwarty-sklep/scanner`
Silnik sklepu: `github.com/otwarty-sklep/engine`

## Baza danych

Dane żyją w **Turso** (SQLite edge). To repo jest publicznym eksportem/widokiem.

## Licencja

Dane: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) — używaj, cytuj źródło.
Kod: MIT
