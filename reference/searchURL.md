# Search for Business URLs

Sends queries to the Brave Search API to identify URLs associated with
businesses. The function processes queries provided in a data frame and
returns link results together with positional information.

## Usage

``` r
searchURL(cfg, dat, file = cfg$get("file"), query_col = cfg$get("query_col"))
```

## Arguments

- cfg:

  A
  [`cfg_search()`](https://statistikat.github.io/taRantula/reference/paramsBraveSearch.md)
  configuration object containing API credentials and query-related
  settings.

- dat:

  A `data.frame` or `data.table` containing variables from which search
  queries were constructed.

- file:

  Optional CSV output for the current input. Defaults to the configured
  filename under `path`. On first use, existing CSV candidates and
  confirmed empty IDs from `<file>.no-results.rds` are associated with
  the supplied queries and settings. Use the original input for
  migration. After migration the database is the source for resuming and
  rebuilding CSVs.

- query_col:

  Character scalar; the name of the column in `dat` that contains
  encoded search queries created via
  [`buildQuery()`](https://statistikat.github.io/taRantula/reference/buildQuery.md).
  Defaults to the configured query column.

## Value

A `data.table` containing the following columns:

- `idcol` – Identifier for the business

- `attributes` – Fields extracted from search results (e.g., link,
  title)

- `position` – Search result ranking position

## Details

Set `SCRAPING_APIKEY_BRAVE` or supply credentials in the search
configuration. Each row needs a unique, non-missing ID. Configure
`db_file` to persist queries, attempts, and ranked candidates in DuckDB.
A CSV job defaults to a database at `<file>.duckdb`. Omitting both
filenames runs in memory.

With `overwrite = FALSE`, a completed search is reused when its ID,
query text, and result settings match. Changing the query, requested
fields, locale, spellcheck, page size, page limit or excluded domains
creates a new version. Timeout and retry changes reuse completed
searches. DuckDB retains earlier versions. A failed or pending search is
retried on the next call. With `overwrite = TRUE`, the three search
tables are cleared for a fresh job.

The default is one page. With `max_pages > 1`, a non-empty page is
followed by another request only if Brave reports more results. Each
page counts toward the configured query limits. Repeated URLs on later
pages are skipped. Positions start at `offset * count + 1` on each page
and retain gaps from short pages, exclusions and duplicates. Candidates
are committed together once all requested pages succeed. A failed page
leaves the whole query retryable from its first page.

`search_queries` records each query's status, raw and retained counts,
and timestamps. `search_attempts` records the zero-based page offset,
HTTP status and error code per attempt. `search_candidates` stores the
requested fields and original Brave ranks. Join the tables on
`query_id`. Successful searches with no hits (`no_hits`) and those with
every candidate excluded locally (`all_filtered`) are complete.

## Examples

``` r
if (FALSE) { # \dontrun{
Sys.setenv(SCRAPING_APIKEY_BRAVE = "your_brave_search_key")

dat <- data.frame(
  id = 1,
  term = "st-georgen-kreischberg"
)
dat$query <- buildQuery(dat, selectCols = "term")

cfg <- paramsBraveSearch(
  id_col = "id",
  query_col = "query",
  blacklisted_urls = "https://www.st-georgen-kreischberg.gv.at/",
  scrape_attributes = c("title", "link", "displayLink", "snippet"),
  verbose = FALSE
)

urls <- searchURL(cfg, dat)
} # }
```
