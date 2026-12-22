# Configuration Management with \`params_manager\`

The `taRantula` package uses an `R6`-based configuration system for
scraping and Brave Search jobs. It validates configuration values before
a job runs.

## The Configuration Hierarchy

The `params_manager` class follows a specific priority when loading
settings:

1.  **Defaults:** Hardcoded values defined in the package.
2.  **YAML File:** Values loaded from an external file (overrides
    defaults).
3.  **Manual Overrides:** Values passed directly in R (overrides
    everything).

## Using the Configuration for a scraping job

The scraper configuration initialized using function
[`paramsScraper()`](https://statistikat.github.io/taRantula/reference/paramsScraper.md)
manages settings for Selenium, robots.txt, and directory paths.

### Initializing

You can initialize with defaults or override specific values
immediately.

``` r

library(taRantula)

# Basic initialization
cfg <- paramsScraper(project = "census_scrape")

# Advanced initialization with nested Selenium settings
cfg <- paramsScraper(
  project = "census_scrape",
  selenium = list(host = "192.168.1.xx", workers = 5)
)
```

### Getting and Setting Values

The class supports a convenient `$`-syntax and character vector syntax
for nested paths.

``` r

# Accessing nested values
cfg$get("selenium$host")
cfg$get(c("selenium", "port"))

# Updating values (automatically triggers validation)
cfg$set("selenium$port", 4445)
cfg$set("robots$check", FALSE)
```

------------------------------------------------------------------------

## Using the Configuration for Brave Search

Initialize the search configuration with
[`paramsBraveSearch()`](https://statistikat.github.io/taRantula/reference/paramsBraveSearch.md).
Use `blacklisted_urls` to discard domains through inline Brave Goggles
rules and local domain filtering.
[`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
reads `SCRAPING_APIKEY_BRAVE` when it needs to send a request.

``` r

# Set up a Brave Search task with a URL blacklist
bcfg <- paramsBraveSearch(
  path = getwd(),
  db_file = "companies.duckdb",
  file = "candidates.csv",
  id_col = "id",
  query_col = "query",
  country = "AT", search_lang = "de", ui_lang = "de-AT",
  count = 10, max_pages = 2, spellcheck = FALSE,
  max_retries = 3, timeout = 30,
  blacklisted_urls = "https://www.st-georgen-kreischberg.gv.at/",
  scrape_attributes = c("title", "link", "displayLink", "snippet"),
  verbose = FALSE
)

# Current state
bcfg$show_config()
```

### Request settings

| Setting | Default | Meaning |
|----|----|----|
| `country` | `"AT"` | Target country. Use `"ALL"` for worldwide results. |
| `search_lang` | `"de"` | Preferred language of the results. |
| `ui_lang` | `"de-AT"` | Locale for response metadata. |
| `spellcheck` | `TRUE` | Allow Brave to correct the query. Set to `FALSE` for names with unusual spellings. |
| `count` | `10` | Results requested per page, from 1 to 20. |
| `max_pages` | `1` | Maximum pages per company, from 1 to 10. |
| `max_retries` | `3` | Extra attempts per page for HTTP 429 with code `RATE_LIMITED`. Zero disables retries. |
| `timeout` | `30` | Seconds per HTTP attempt, at least 0.001. Fractional seconds are allowed. |

Use the codes listed in the [Brave Web Search
reference](https://api-dashboard.search.brave.com/api-reference/web/search/get).
All three locale settings are independent. Changing `country` alone
leaves both languages unchanged. For example, save the following as
`brave.yaml` for French-language results in Switzerland.

``` yaml
country: "CH"
search_lang: "fr"
ui_lang: "fr-CH"
spellcheck: false
count: 10
max_pages: 2
max_retries: 1
timeout: 15
```

``` r

cfg <- paramsBraveSearch("brave.yaml", id_col = "id", query_col = "query")
cfg$update(list(count = 5, max_pages = 3))
cfg$export("brave-updated.yaml")
```

### Pages, ranks and retries

Each page uses a separate request and counts toward `max_query_rate` and
`max_queries`. The search starts at offset zero. It requests the next
page only when the current page has results, Brave sets
`query.more_results_available` to true and the page limit allows it. A
page entirely excluded by local filtering can still lead to another
page.

For `count = 10`, the first result of the second page has
`position = 11`, even when the first page was short. If an exact URL
occurs on several pages, the search keeps its first occurrence.
Positions retain gaps from overlapping pages and excluded domains.

By default, each page gets one initial attempt and up to three retries.
Temporary rate limits use Brave’s reset header when available. Quota and
authentication errors stop the job immediately. DuckDB records every
attempt with its zero-based `page_offset`, including retries. Attempts
from databases created before pagination have offset zero.

### Resuming a job

Set `path` to an existing, persistent directory for cross-session jobs.
Without a configured path, the default is R’s session-specific
[`tempdir()`](https://rdrr.io/r/base/tempfile.html). Relative filenames
use the path from YAML unless the caller supplies `path`. Printed and
exported search settings omit credentials.

DuckDB saves a company’s outcome and candidates together after all
requested pages succeed. If the second page fails, the next run restarts
that company from the first page. Completed companies with matching
settings are skipped. A change to the country, either language,
spellcheck, page size or page limit creates a new query version.
Changing retry or timeout settings preserves completed searches.

`save_every_n` controls intermediate CSV exports. Setting it to zero
keeps the final CSV and disables intermediate snapshots. The CSV and
return value reflect the current input in row and rank order. Setting
`overwrite = TRUE` clears the three search tables, including the attempt
history, for a fresh job.

The `search_queries` table stores company IDs as text, the submitted
query, effective settings, result counts and timestamps. Its `query_id`
links to `search_attempts` for HTTP status and error codes and to
`search_candidates` for the requested attributes and original rankings.
A query with status `success`, `no_hits` or `all_filtered` is complete.
Pending and failed queries run again on restart. Only local exclusions
are counted as filtered when Brave has already applied Goggles.

When migrating a legacy CSV, use the original input and settings on the
first run. Older files lack query fingerprints. The importer associates
ranked candidates and confirmed empty IDs from the adjacent
`.no-results.rds` with that input and marks their source as `legacy`. It
repeats searches with ambiguous ID-only rows, conflicting ranks or
candidates that violate current exclusions. A non-default locale,
disabled spellcheck or a multi-page request triggers a fresh search for
all legacy IDs. Keep the DuckDB file for subsequent restarts.

------------------------------------------------------------------------

## Portability: Exporting and Importing YAML

A key feature for reproducible research is the ability to save your
configuration to a file. This allows you to share the exact scraper
settings with colleagues or use them in a CI/CD pipeline.

### Exporting

``` r

# Save your current configuration
cfg$export("my_config.yaml")

# You can also save just the package defaults as a template
cfg$write_defaults("template.yaml")
```

### Importing

``` r

# Recreate a scraper state from a YAML file
new_cfg <- paramsScraper(config_file = "my_config.yaml")
```

------------------------------------------------------------------------

## Built-in Validation

The `params_manager` provides strict type and range checking. If you
attempt to set an invalid value, the package will throw an informative
error immediately.

``` r

# This will trigger an error (port must be an integerish number <= 65535)
try(cfg$set("selenium$port", 99999))

# This will trigger an error (scrape_attributes must be one of the allowed fields)
try(gcfg$set("scrape_attributes", "raw_html"))
```

------------------------------------------------------------------------

## Summary of Methods

| Method                  | Description                                      |
|:------------------------|:-------------------------------------------------|
| `$get(key)`             | Retrieves a value (supports nested `$`).         |
| `$set(key, val)`        | Updates a value and validates the top-level key. |
| `$update(list)`         | Merges a named list into the config.             |
| `$show_config()`        | Returns the full configuration list.             |
| `$export(file)`         | Saves the current state to a YAML file.          |
| `$write_defaults(file)` | Saves the default template to a YAML file.       |
