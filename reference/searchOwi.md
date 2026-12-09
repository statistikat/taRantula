# Search keyword occurrences in OWI output

Searches OWI parquet files and returns rows where `keyword` occurs in a
selected text field. The default field is `main_content`. Parquet files
are queried directly with DuckDB.

## Usage

``` r
searchOwi(
  parquet_path,
  keyword,
  field = "main_content",
  select = c("id", "url", "title", "url_domain", "url_suffix", "language", "warc_date",
    field),
  exclude_domains = NULL,
  ignore_case = TRUE,
  fixed = TRUE,
  limit = NULL,
  as_data_table = TRUE
)
```

## Arguments

- parquet_path:

  Character scalar path, or directory containing parquet files, such as
  the `parquet_path` returned by
  [`runOwiSliceQuery()`](https://statistikat.github.io/taRantula/reference/runOwiSliceQuery.md)
  or a duckdb connection object.

- keyword:

  Character scalar to search for.

- field:

  Character scalar naming the text field to search.

- select:

  Character vector of columns to return. Missing columns are ignored.
  The search field is always included for filtering.

- exclude_domains:

  Optional character vector of domain names to exclude from results.
  Values may be domains or URLs. They are compared against OWI's
  `url_domain` column and, when available, reconstructed
  `url_domain.url_suffix` values after trimming, lower-casing, and
  removing a leading `www.`.

- ignore_case:

  Logical scalar. If `TRUE`, match case-insensitively.

- fixed:

  Logical scalar. If `TRUE`, treat `keyword` as literal text. Otherwise
  `keyword` is interpreted as a regular expression.

- limit:

  Optional integerish scalar limiting the number of returned rows.

- as_data_table:

  Logical scalar. If `TRUE`, return a `data.table`; otherwise return a
  `data.frame`.

## Value

A `data.table` or `data.frame` containing matching rows.

## Examples

``` r
# searchOwi("/path/to/*.parquet", keyword = "Impressum")
```
