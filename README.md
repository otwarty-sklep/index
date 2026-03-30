# otwarty-sklep/index

Otwarty rejestr polskich sklepów e-commerce dla agentów AI.

## Co to jest

**Rejestr zasobów, nie kopia danych.** Mówi agentom AI "gdzie szukać", nie "co jest".

Agent czyta rejestr → dostaje linki do sitemap, feed, UCP endpoint → sam crawluje po świeże dane.

## Format (registry.jsonl)

Jedna linia = jeden sklep:

```json
{
  "domain": "example-sklep.pl",
  "name": "Example Sklep",
  "platform": "shoper",
  "resources": {
    "sitemap": "https://example-sklep.pl/sitemap.xml",
    "feed": "https://example-sklep.pl/feed/products.xml",
    "ucp": "https://example-sklep.pl/.well-known/ucp"
  },
  "schema_org": true,
  "jsonld_product": true,
  "score": 12,
  "robots": {
    "GPTBot": "allow",
    "OAI-SearchBot": "unset",
    "ClaudeBot": "allow",
    "PerplexityBot": "unset",
    "Amazonbot": "block"
  }
}
```

### Pola

| Pole | Opis |
|---|---|
| `domain` | Domena sklepu |
| `name` | Nazwa sklepu (z `<title>`) |
| `platform` | Platforma (shoper, woocommerce, prestashop, idosell, shopify, magento, skyshop, redcart) |
| `resources.sitemap` | URL sitemap.xml |
| `resources.feed` | URL feedu produktowego |
| `resources.ucp` | URL endpointu UCP (jeśli istnieje) |
| `schema_org` | Czy strona ma schema.org markup |
| `jsonld_product` | Czy ma JSON-LD z typem Product |
| `score` | AI readiness score (0-14) |
| `robots` | Polityka robots.txt wobec botów AI |

### Czego tu NIE ma

- Statusów skanowania, dat, kolejek — to wewnętrzne dane scannera (Turso)
- Produktów, cen, opisów — to dane sklepów, nie rejestru
- Danych osobowych, NIP-ów — to nie baza firm

## Dla kogo

- **Agenci AI** — punkt startowy do discovery polskich sklepów
- **Sprzedawcy** — sprawdź swój AI readiness score
- **Community** — kontrybuuj sklepy, zgłaszaj poprawki przez PR

## Licencja

Dane: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)
Kod: MIT
