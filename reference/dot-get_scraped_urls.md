# Retrieve Scraped URLs from a DuckDB Database

Reads successfully scraped URLs from the results table of a DuckDB
database.

## Usage

``` r
.get_scraped_urls(db_file)
```

## Arguments

- db_file:

  Character path to the DuckDB database file.

## Value

A data frame with the columns url, url_actual, and status. Returns an
empty data frame if the database file or the results table is missing.

## Details

This function establishes a read-only connection to the database and
extracts metadata for URLs that have been processed successfully. It
returns a data frame containing the requested URL fields. The connection
is automatically terminated upon exit to ensure database integrity.
