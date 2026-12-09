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

  Optional CSV filename to which results will be written. If the file
  exists and `overwrite = FALSE` is set in `cfg`, searches with saved
  candidates or a confirmed empty result are skipped. The adjacent
  `<file>.no-results.rds` stores the IDs of successful searches without
  candidates. Keep the two files together when moving or copying a job.
  Defaults to the configured filename, resolved relative to the
  configured path.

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
configuration.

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
