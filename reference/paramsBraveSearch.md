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
paramsBraveSearch(config_file = NULL, path = tempdir(), ...)
```

## Format

An [`R6::R6Class`](https://r6.r-lib.org/reference/R6Class.html)
generator object.

## Arguments

- config_file:

  Optional path to a YAML configuration file.

- path:

  Path to a directory used for storing downloaded data. Defaults to
  [`tempdir()`](https://rdrr.io/r/base/tempfile.html).

- ...:

  Additional named configuration overrides. Use `count` to request 1 to
  20 results per query (default: `10`). Use `blacklisted_urls` to
  discard domains through inline Goggles rules and local domain
  filtering.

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

- [`cfg_search$defaults()`](#method-cfg_search-defaults)

- [`cfg_search$clone()`](#method-cfg_search-clone)

Inherited methods

- `params_manager$export()`
- `params_manager$get()`
- `params_manager$load_config()`
- `params_manager$print()`
- `params_manager$set()`
- `params_manager$show_config()`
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

    cfg_search$new(config_file = NULL, path = tempdir(), ...)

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

  - `save_every_n`: Interval in queries for saving intermediate results.
    Set to `0` to save only after the search (default: `500`).

  - `provider`: Search API provider (`"brave"`).

  - `count`: Number of results to request per query, from 1 to 20
    (default: `10`).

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

  - `file`: Filename (relative to `path`) for saving results. If `NULL`,
    results are not written to disk. Uses
    [`data.table::fwrite()`](https://rdrr.io/pkg/data.table/man/fwrite.html)
    internally.

  - `overwrite`: Logical. If `TRUE`, existing files are overwritten. If
    `FALSE`, existing data are loaded via
    [`data.table::fread()`](https://rdrr.io/pkg/data.table/man/fread.html)
    and new results are appended. Ensure column names match when
    appending (default: `FALSE`).

  - `credentials`: A named list with a Brave Search API key under
    `"key"` or `"SCRAPING_APIKEY_BRAVE"`. If omitted,
    [`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
    reads the key from the environment variable `SCRAPING_APIKEY_BRAVE`
    when it runs. See also
    [`getBraveCreds()`](https://statistikat.github.io/taRantula/reference/getBraveCreds.md).

- `path`:

  Path to the directory where project data are stored. Overrides the
  `path` setting in `config_file`.

- `...`:

  Named arguments used to override specific configuration settings.
  These take precedence over both `config_file` and default values.

#### Returns

A configured object of class `cfg_search`.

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

- `save_every_n` – save interval

- `provider` – search API provider

- `count` – number of results to request per query

- `scrape_attributes` – which search result fields to keep

- `verbose` – print progress messages

- `max_queries` – maximum queries per 24h

- `max_query_rate` – queries per 100 seconds

- `file` – output file (or `NULL`)

- `overwrite` – overwrite output file or append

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
  count = 20,
  blacklisted_urls = c("example.com", "https://spam.test/page"),
  verbose = FALSE
)
```
