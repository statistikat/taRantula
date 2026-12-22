# taRantula

[![check](https://github.com/statistikat/taRantula/actions/workflows/check.yaml/badge.svg)](https://github.com/statistikat/taRantula/actions/workflows/check.yaml)

**taRantula** is an `R` package for large-scale web scraping. It
integrates Selenium for JavaScript-rendered pages and `httr2` for static
content, using DuckDB and Parquet files for persistent storage.

------------------------------------------------------------------------

## Key Features

- **Dual Engines**: Switches between **Selenium 4** (for dynamic
  JavaScript sites) and **httr2** (for fast static content extraction).
- **Persistent Storage**: Stores scraped data in **Parquet** format,
  managed via a **DuckDB** backend for SQL-based querying and crash
  resilience.
- **Selenium Grid Support**: Configured for containerized Hub/Node
  architectures and high-memory environments.
- **Fault Tolerance**: Includes a snapshotting mechanism to resume
  interrupted scraping jobs from the last saved state.
- **Parallel Processing**: Distributes workloads across multiple workers
  using the `future` framework.
- **Brave Search** builds ranked lists of URL candidates.
- **Regex Extraction**: Extracts emails, VAT/UID numbers, and custom
  text patterns directly from collected data.

## Configuration (`params_manager`)

The package uses an `R6`-based configuration system with strict type
validation:

- **[`paramsScraper()`](https://statistikat.github.io/taRantula/reference/paramsScraper.md)**:
  Configures general web crawling and browser rendering settings.
- **[`paramsBraveSearch()`](https://statistikat.github.io/taRantula/reference/paramsBraveSearch.md)**
  configures Brave Search languages, pagination, retries, rate limits
  and optional domain blacklists.
- **YAML Support**: Imports and exports configuration files for
  reproducible pipelines.

## Compliance and Safety

- **Robots.txt Enforcement**: Automated parsing with internal caching to
  respect site permissions.
- **Graceful Termination**: Signaling mechanisms ensure workers exit
  cleanly without corrupting the database.
- **Redirect Tracking**: Logs and tracks URL changes from the initial
  request to the final browser state.

------------------------------------------------------------------------

## Installation

``` r

# Install from GitHub
remotes::install_github("statistikat/taRantula")
```

## Quick Start

For deployment in containerized environments, see the **[Intro Vignette:
Docker-based Selenium
Setup](https://statistikat.github.io/taRantula/articles/Intro.html)**.

``` r

library(taRantula)

# Configure settings
cfg <- paramsScraper()
cfg$set("selenium$host", "localhost")
cfg$set("selenium$port", 4444L)
cfg$set("storage$path", "scraping_results.duckdb")

# Define target URLs
cfg$set("urls", c("https://www.statistik.at", "https://r-project.org"))

# Initialize the scraper
scraper <- UrlScraper$new(config = cfg)

# Execute job
scraper$scrape()

# Extract data using regex (e.g., emails)
emails <- scraper$regex_extract(pattern = "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+")

# Retrieve full results
results <- scraper$results()

# Shut down cleanly
scraper$stop()
```

## Search URL Candidates

Set `SCRAPING_APIKEY_BRAVE` in your environment or in `.Renviron` for
local R sessions. By default, taRantula asks for one page of ten results
in German for Austria. This example requests up to two pages and turns
off spelling corrections to keep the company name as entered.

``` r

library(taRantula)

queries <- data.frame(
  id = 1,
  term = "st-georgen-kreischberg"
)
queries$query <- buildQuery(queries, selectCols = "term")

cfg <- paramsBraveSearch(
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

urls <- searchURL(cfg, queries)
```

Use `count` for results per page (1–20) and `max_pages` for the page
limit (1–10). Each additional page costs another request. The search
stops when Brave stops reporting more results or returns an empty page.
If a URL reappears on a later page, the first rank is kept. The
[configuration
guide](https://statistikat.github.io/taRantula/articles/Config.html)
covers the options and YAML examples.

Use a persistent directory for jobs that span R sessions. Each company
ID must be unique within the input.
[`buildQuery()`](https://statistikat.github.io/taRantula/reference/buildQuery.md)
skips missing and blank components and rejects rows with no search
terms.

DuckDB saves a query’s candidates together after all its pages succeed.
If a later page fails, calling
[`searchURL()`](https://statistikat.github.io/taRantula/reference/searchURL.md)
again restarts that company from page one. Changes to the query,
languages, country, spellcheck, page size, page limit, requested fields
or exclusions create a new version. Changing `timeout` or `max_retries`
preserves completed results. The returned table and CSV contain only the
current input’s candidates.

With just `file` configured, the database is `<file>.duckdb`. With just
`db_file`, the search writes directly to DuckDB. Omitting both runs in
memory. Use one database per job. Setting `overwrite = TRUE` clears the
job’s query, candidate and attempt history.

To inspect failures and empty results after the search, join the tables
on `query_id` or read the status counts directly.

``` r

con <- DBI::dbConnect(duckdb::duckdb(), dbdir = "companies.duckdb", read_only = TRUE)
DBI::dbGetQuery(con, "SELECT status, count(*) AS queries FROM search_queries GROUP BY status")
DBI::dbDisconnect(con, shutdown = TRUE)
```

## Production Deployment

The package includes `docker-compose` templates to deploy a **Selenium
Grid** alongside the `R` environment. Detailed instructions are
available in the documentation vignettes.
