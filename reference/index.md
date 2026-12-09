# Package index

## Scraping

The main engines for web data extraction.

- [`paramsScraper()`](https://statistikat.github.io/taRantula/reference/paramsScraper.md)
  : Scraper Configuration Class
- [`UrlScraper`](https://statistikat.github.io/taRantula/reference/UrlScraper.md)
  : UrlScraper R6 Class for Parallel Web Scraping with Selenium
- [`extractLinks()`](https://statistikat.github.io/taRantula/reference/extractLinks.md)
  : Extract Hyperlinks from an HTML Document

## Searching

Defining parameters for Scraping/Search Jobs

- [`paramsBraveSearch()`](https://statistikat.github.io/taRantula/reference/paramsBraveSearch.md)
  : Search API Configuration Class
- [`buildQuery()`](https://statistikat.github.io/taRantula/reference/buildQuery.md)
  : Build Encoded Search Queries
- [`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
  : Search for Business URLs
- [`searchOwi()`](https://statistikat.github.io/taRantula/reference/searchOwi.md)
  : Search keyword occurrences in OWI output
- [`runOwiSliceQuery()`](https://statistikat.github.io/taRantula/reference/runOwiSliceQuery.md)
  : Run an OWI query slice
- [`getBraveCreds()`](https://statistikat.github.io/taRantula/reference/getBraveCreds.md)
  : Retrieve Brave Search Credentials

## Internal helpers

- [`.get_scraped_urls()`](https://statistikat.github.io/taRantula/reference/dot-get_scraped_urls.md)
  : Retrieve Scraped URLs from a DuckDB Database
