# Search API Configuration Class

`cfg_search` is an R6 class that inherits from
[`params_manager`](https://statistikat.github.io/taRantula/reference/params_manager.md)
and manages configuration for Brave Search queries.

It handles:

- Definition of default parameters for search jobs

- YAML-based configuration overrides

- Programmatic overrides via `...`

- Validation of all relevant configuration fields

This convenience wrapper creates a cfg_search object configured for the
Brave Search API.
[`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
uses `SCRAPING_APIKEY_BRAVE` when credentials are omitted from the
configuration.

## Usage

``` r
paramsBraveSearch(config_file = NULL, path = NULL, ...)
```

## Format

An [`R6::R6Class`](https://r6.r-lib.org/reference/R6Class.html)
generator object.

## Arguments

- config_file:

  Optional path to a YAML configuration file.

- path:

  Directory for relative CSV and DuckDB filenames. When omitted, use the
  YAML setting or [`tempdir()`](https://rdrr.io/r/base/tempfile.html) if
  the YAML omits it.

- ...:

  Additional named configuration overrides. Use `db_file` to store
  durable search progress and `file` for CSV output. A CSV automatically
  gets a companion `<file>.duckdb` unless `db_file` is set. Set
  `country`, `search_lang`, `ui_lang` and `spellcheck` to control how
  Brave interprets a query. Use `count` for the page size and
  `max_pages` for the page limit. Use `timeout` and `max_retries` to
  control requests. Use `blacklisted_urls` to discard domains through
  inline Goggles rules and local domain filtering.

## Value

A `cfg_search` object with `provider = "brave"`.

## Key Features

- Built-in defaults suitable for most scraping workflows

- Support for Brave Search API credentials

- Control over query frequency and batching

- Control over which metadata fields to keep from API responses

- Optional saving of results to disk

## Super class

`params_manager` -\> `cfg_search`

## Methods

### Public methods

- [`cfg_search$new()`](#method-cfg_search-initialize)

- [`cfg_search$load_config()`](#method-cfg_search-load_config)

- [`cfg_search$show_config()`](#method-cfg_search-show_config)

- [`cfg_search$defaults()`](#method-cfg_search-defaults)

- [`cfg_search$clone()`](#method-cfg_search-clone)

Inherited methods

- `params_manager$export()`
- `params_manager$get()`
- `params_manager$print()`
- `params_manager$set()`
- `params_manager$update()`
- `params_manager$write_defaults()`

------------------------------------------------------------------------

### `cfg_search$new()`

Initialize a new `cfg_search` configuration object.

The load precedence is:

1.  Defaults

2.  YAML configuration file (if provided)

3.  Programmatic overrides via `...`

#### Usage

    cfg_search$new(config_file = NULL, path = NULL, ...)

#### Arguments

- `config_file`:

  (Optional) Path to a YAML configuration file. Supported settings
  include:

  - `path`: Directory where output data are stored.

  - `id_col`: Column name serving as a unique identifier for each entity
    (default: `"ID"`).

  - `query_col`: Column name containing the search queries. Must be
    created via
    [`buildQuery()`](https://statistikat.github.io/taRantula/reference/buildQuery.md)
    (default: `NULL`).

  - `print_every_n`: Interval in queries for displaying progress
    messages. Set to `0` to disable these messages (default: `100`).

  - `save_every_n`: Interval in queries between optional CSV snapshots
    (default: `500`). Set to `0` to disable intermediate CSV snapshots.
    DuckDB records progress after each query.

  - `provider`: Search API provider (`"brave"`).

  - `country`: Brave country code (default `"AT"`). Use `"ALL"` for
    worldwide results.

  - `search_lang`: Preferred result language (default `"de"`).

  - `ui_lang`: Locale for response metadata (default `"de-AT"`). See the
    [Brave Web Search
    reference](https://api-dashboard.search.brave.com/api-reference/web/search/get)
    for supported country and language codes.

  - `spellcheck`: Allow Brave to correct the query (default `TRUE`).

  - `count`: Number of results requested per page, from 1 to 20 (default
    `10`).

  - `max_pages`: Maximum number of pages per query, from 1 to 10
    (default `1`). Additional pages require additional requests. See
    [`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
    for ranking.

  - `max_retries`: Retries after the initial request for each page when
    Brave reports a temporary rate limit (default `3`). Set to `0` for
    one attempt.

  - `timeout`: Time limit in seconds per HTTP attempt (default `30`,
    minimum `0.001`).

  - `scrape_attributes`: Character vector. Specifies which data to
    extract from results. One or more of: `"title"`, `"link"`,
    `"displayLink"`, `"snippet"` (default: `c("link", "displayLink")`).

  - `blacklisted_urls`: Character vector of domains or URLs to discard
    from Brave Search results through inline Goggles rules and local
    domain filtering (default: `NULL`).

  - `verbose`: Logical. Should progress updates be printed to the
    console? (default: `TRUE`).

  - `max_queries`: Maximum queries allowed per 24-hour period. If
    reached, the search waits before sending another query. Set to `0`
    to disable the daily limit (default: `10000`).

  - `max_query_rate`: Maximum number of queries allowed per 100 seconds.
    Set to `0` to disable this limit (default: `100`).

  - `file`: Optional CSV filename for ranked candidates. Relative
    filenames are resolved under `path` (default: `NULL`).

  - `db_file`: Optional DuckDB filename for search progress, requests
    and candidates. Relative filenames are resolved under `path`. If
    omitted, a CSV job uses `<file>.duckdb`. With both filenames
    omitted, the search runs in memory.

  - `overwrite`: Start a fresh search when `TRUE`. When `FALSE` (the
    default), resume completed queries with matching settings.

  - `credentials`: A named list with a Brave Search API key under
    `"key"` or `"SCRAPING_APIKEY_BRAVE"`. If omitted,
    [`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
    reads the key from the environment variable `SCRAPING_APIKEY_BRAVE`
    when it runs. Printed and exported configurations omit the key. To
    access explicitly supplied credentials use `cfg$get("credentials")`.
    See also
    [`getBraveCreds()`](https://statistikat.github.io/taRantula/reference/getBraveCreds.md).

- `path`:

  Path to the directory where project data are stored. Overrides the
  `path` setting in `config_file` when supplied.

- `...`:

  Named arguments used to override specific configuration settings.
  These take precedence over both `config_file` and default values.

#### Returns

A configured object of class `cfg_search`.

------------------------------------------------------------------------

### `cfg_search$load_config()`

Load and validate all effective search settings.

#### Usage

    cfg_search$load_config(config_file = NULL, ...)

#### Arguments

- `config_file`:

  Optional path to a YAML configuration file.

- `...`:

  Named overrides applied after YAML values.

#### Returns

A named list of search settings.

------------------------------------------------------------------------

### `cfg_search$show_config()`

Return the current search settings with credentials omitted.

#### Usage

    cfg_search$show_config()

#### Returns

A named list suitable for printing and YAML export.

------------------------------------------------------------------------

### `cfg_search$defaults()`

Return the default configuration settings for Search.

#### Usage

    cfg_search$defaults()

#### Returns

A named list containing default values for:

- `path` – directory to store output

- `id_col` – identifier column

- `query_col` – column containing query strings

- `print_every_n` – progress message interval

- `save_every_n` – CSV snapshot interval

- `provider` – search API provider

- `country`, `search_lang`, `ui_lang` – search region, language and
  metadata locale

- `spellcheck` – allow query corrections

- `count`, `max_pages` – results per page and maximum number of pages

- `max_retries`, `timeout` – retries per page and seconds per HTTP
  attempt

- `scrape_attributes` – which search result fields to keep

- `verbose` – print progress messages

- `max_queries` – maximum queries per 24h

- `max_query_rate` – queries per 100 seconds

- `file` – optional CSV output file

- `db_file` – optional DuckDB file for search state

- `overwrite` – start a fresh search or resume

- `credentials` – list with explicitly supplied credentials

- `blacklisted_urls` – domains or URLs to discard for Brave Search

------------------------------------------------------------------------

### `cfg_search$clone()`

The objects of this class are cloneable with this method.

#### Usage

    cfg_search$clone(deep = FALSE)

#### Arguments

- `deep`:

  Whether to make a deep clone.

## Examples

``` r
cfg <- paramsBraveSearch(
  country = "CH", search_lang = "fr", ui_lang = "fr-CH",
  count = 10, max_pages = 2, spellcheck = FALSE,
  max_retries = 3, timeout = 30,
  blacklisted_urls = c("example.com", "https://spam.test/page"),
  verbose = FALSE
)
```
