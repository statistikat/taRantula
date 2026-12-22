#' @title Search for Business URLs
#'
#' @description
#' Sends queries to the Brave Search API to identify URLs
#' associated with businesses. The function processes queries provided in a
#' data frame and returns link results together with positional information.
#'
#' @details
#' Set `SCRAPING_APIKEY_BRAVE` or supply credentials in the search configuration.
#' Each row needs a unique, non-missing ID. Configure `db_file` to persist
#' queries, attempts, and ranked candidates in DuckDB. A CSV job defaults to
#' a database at `<file>.duckdb`. Omitting both filenames runs in memory.
#'
#' With `overwrite = FALSE`, a completed search is reused when its ID, query
#' text, and result settings match. Changing the query, requested fields,
#' locale, spellcheck, page size, page limit or excluded domains creates a
#' new version. Timeout and retry changes reuse completed searches. DuckDB retains
#' earlier versions. A failed or pending search is retried on the next call.
#' With `overwrite = TRUE`, the three search tables are cleared for a fresh job.
#'
#' The default is one page. With `max_pages > 1`, a non-empty page is followed
#' by another request only if Brave reports more results. Each page counts
#' toward the configured query limits. Repeated URLs on later pages are
#' skipped. Positions start at `offset * count + 1` on each page and retain
#' gaps from short pages, exclusions and duplicates. Candidates are committed
#' together once all requested pages succeed. A failed page leaves the whole
#' query retryable from its first page.
#'
#' `search_queries` records each query's status, raw and retained counts, and
#' timestamps. `search_attempts` records the zero-based page offset, HTTP status
#' and error code per attempt.
#' `search_candidates` stores the requested fields and original Brave ranks.
#' Join the tables on `query_id`. Successful searches with no hits (`no_hits`)
#' and those with every candidate excluded locally (`all_filtered`) are complete.
#'
#' @param cfg A [`cfg_search()`] configuration object containing API
#'   credentials and query-related settings.
#' @param dat A `data.frame` or `data.table` containing variables from which
#'   search queries were constructed.
#' @param file Optional CSV output for the current input. Defaults to the
#'   configured filename under `path`. On first use, existing CSV candidates
#'   and confirmed empty IDs from `<file>.no-results.rds` are associated with
#'   the supplied queries and settings. Use the original input for migration.
#'   After migration the database is the source for resuming and rebuilding CSVs.
#' @param query_col Character scalar; the name of the column in `dat` that
#'   contains encoded search queries created via [`buildQuery()`]. Defaults
#'   to the configured query column.
#'
#' @return
#' A `data.table` containing the following columns:
#' * `idcol` – Identifier for the business
#' * `attributes` – Fields extracted from search results (e.g., link, title)
#' * `position` – Search result ranking position
#'
#' @export
#'
#' @examples
#' \dontrun{
#' Sys.setenv(SCRAPING_APIKEY_BRAVE = "your_brave_search_key")
#'
#' dat <- data.frame(
#'   id = 1,
#'   term = "st-georgen-kreischberg"
#' )
#' dat$query <- buildQuery(dat, selectCols = "term")
#'
#' cfg <- paramsBraveSearch(
#'   id_col = "id",
#'   query_col = "query",
#'   blacklisted_urls = "https://www.st-georgen-kreischberg.gv.at/",
#'   scrape_attributes = c("title", "link", "displayLink", "snippet"),
#'   verbose = FALSE
#' )
#'
#' urls <- searchURL(cfg, dat)
#' }
searchURL <- function(cfg, dat, file = cfg$get("file"), query_col = cfg$get("query_col")) {
  stopifnot(inherits(cfg, "cfg_search"))

  params <- cfg$show_config()
  if (!identical(params$provider, "brave")) {
    rlang::abort("Use paramsBraveSearch() to configure Brave Search.")
  }
  id_col <- params$id_col
  if (!is.null(file) && (!rlang::is_string(file) || !nzchar(trimws(file)))) {
    rlang::abort("`file` must be a non-empty filename or NULL.")
  }
  if (missing(file) && !is.null(file) && !fs::is_absolute_path(file)) {
    file <- fs::path(params$path, file)
  }

  if (is.null(query_col)) {
    rlang::abort("Specify the query column with `query_col` or in the search configuration.")
  }

  if (!inherits(dat, "data.frame")) {
    rlang::abort("dat needs to be a data.frame or data.table")
  }
  if (!rlang::is_string(id_col) || !id_col %in% names(dat)) {
    rlang::abort("`id_col` is not a column within `dat`")
  }
  if (!rlang::is_string(query_col) || !query_col %in% names(dat)) {
    rlang::abort("`query_col` is not a column within `dat`")
  }
  if (anyDuplicated(names(dat)[names(dat) %in% c(id_col, query_col)])) {
    rlang::abort("The ID and query column names must be unique in `dat`.")
  }
  if (!identical(attr(dat[[query_col]], "query_attr"), "built_encoded_query")) {
    rlang::abort(glue::glue(
      "`{query_col}` was not constructed using buildQuery()"
    ))
  }

  ids <- dat[[id_col]]
  if (!is.atomic(ids) || !is.null(dim(ids)) || anyNA(ids) ||
      any(!nzchar(trimws(as.character(ids)))) || anyDuplicated(search_id_text(ids))) {
    rlang::abort("`id_col` must contain unique, non-missing, non-blank company IDs.")
  }
  if (id_col %in% c(params$scrape_attributes, "position")) {
    rlang::abort("`id_col` conflicts with a search result column.")
  }
  queries <- dat[[query_col]]
  if (!is.character(queries) || !is.null(dim(queries)) || anyNA(queries) ||
      any(!nzchar(trimws(urltools::url_decode(queries))))) {
    rlang::abort("Every row must have a non-empty search query.")
  }

  blocked_domains <- sort(normalize_brave_blacklist(params$blacklisted_urls), method = "radix")
  goggles <- brave_blacklist_goggles(blocked_domains)
  db_file <- search_database_path(params, file)
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), dbdir = db_file)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  check_search_outputs(file, db_file)
  job <- prepare_search(con, ids, queries, params, goggles, file, cfg$get("credentials"))
  pending <- job$pending
  if (params$verbose && nrow(pending) > 0L) {
    rlang::inform(glue::glue("Sending {nrow(pending)} pending queries..."))
  }

  # Throttle page requests across the entire job, including follow-up pages.
  sent_at <- numeric(nrow(pending) * params$max_pages)
  request_index <- 0L
  before_page <- function() {
    request_index <<- request_index + 1L
    rate_reset <- search_limit_reset(sent_at, request_index, params$max_query_rate, 100)
    daily_reset <- search_limit_reset(sent_at, request_index, params$max_queries, 86400)
    wait_time <- max(rate_reset, daily_reset) - as.numeric(Sys.time())
    if (wait_time > 0) {
      if (params$verbose) {
        rlang::inform(glue::glue(
          "Waiting {round(wait_time, 1)} seconds for the configured query limit."
        ))
      }
      Sys.sleep(wait_time)
    }

    sent_at[request_index] <<- as.numeric(Sys.time())
  }

  last_exported_row <- 0L
  for (q in seq_len(nrow(pending))) {
    query_id <- pending$query_id[q]
    tryCatch({
      result <- brave_search_pages(
        query = queries[pending$row_no[q]],
        creds = job$creds,
        params = params,
        goggles = goggles,
        blocked_domains = blocked_domains,
        before_page = before_page,
        on_attempt = function(http_status, error_code, offset) {
          record_search_attempt(con, query_id, http_status, error_code, offset)
        }
      )
      save_search_result(con, query_id, result$urls, result$raw_count)
    }, error = function(condition) {
      DBI::dbExecute(con, "UPDATE search_queries SET status = 'failed',
        updated_at = CURRENT_TIMESTAMP WHERE query_id = ?", params = list(query_id))
      if (!is.null(file)) {
        export_search_results(con, ids, params, file)
      }
      stop(condition)
    })

    if (params$verbose && params$print_every_n > 0 && q %% params$print_every_n == 0) {
      rlang::inform(glue::glue("Number of queries processed: {q}"))
    }
    if (!is.null(file) && q < nrow(pending) &&
        params$save_every_n > 0 && q %% params$save_every_n == 0) {
      export_search_results(con, ids, params, file, last_exported_row, pending$row_no[q])
      last_exported_row <- pending$row_no[q]
    }
  }

  if (params$verbose && nrow(pending) > 0L) {
    elapsed <- round(as.numeric(Sys.time()) - sent_at[1L], 1)
    rlang::inform(glue::glue("All queries processed in {elapsed} seconds."))
  }
  export_search_results(con, ids, params, file)
}

brave_search_pages <- function(query, creds, params, goggles, blocked_domains, before_page, on_attempt) {
  pages <- vector("list", params$max_pages)
  raw_count <- 0L
  seen <- character()
  # Keep the link until we have resolved overlap, even for title-only output.
  fields <- union(params$scrape_attributes, "link")
  for (page in seq_len(params$max_pages)) {
    offset <- page - 1L
    before_page()
    response <- query_brave_search_api(
      query = query, creds = creds, goggles = goggles, config = params, offset = offset,
      on_attempt = function(http_status, error_code) on_attempt(http_status, error_code, offset)
    )
    n <- length(response$web$results)
    raw_count <- raw_count + n
    hits <- brave_search_results(response, fields, blocked_domains)
    if (offset > 0L) {
      hits[["position"]] <- hits[["position"]] + offset * as.integer(params$count)
      hits <- hits[!hits[["link"]] %in% seen]
    }
    seen <- c(seen, hits[["link"]])
    pages[[page]] <- hits
    if (!n || !isTRUE(response$query$more_results_available)) break
  }
  urls <- data.table::rbindlist(pages)
  if (!"link" %in% params$scrape_attributes) urls[["link"]] <- NULL
  list(urls = urls, raw_count = raw_count)
}

search_limit_reset <- function(sent_at, query_index, limit, window_seconds) {
  if (limit > 0 && query_index > limit) {
    return(sent_at[query_index - limit] + window_seconds)
  }
  -Inf
}

brave_blacklist_goggles <- function(domains) {
  if (length(domains) == 0L) {
    return(NULL)
  }

  paste(
    c(
      "! name: URL Blacklist",
      "! description: Excludes domains from the supplied URL blacklist",
      "! public: false",
      "! author: taRantula",
      "",
      paste0("$discard,site=", domains)
    ),
    collapse = "\n"
  )
}

normalize_brave_blacklist <- function(blacklisted_urls) {
  urls <- trimws(blacklisted_urls)
  urls <- urls[!is.na(urls) & nzchar(urls)]
  domains <- brave_result_domains(sub("^//", "", urls))
  valid_domain <- "^[\\p{L}\\p{M}\\p{N}-]+(?:\\.[\\p{L}\\p{M}\\p{N}-]+)*$"
  if (anyNA(domains) || any(!grepl(valid_domain, domains, perl = TRUE))) {
    rlang::abort("`blacklisted_urls` must contain domain names or URLs with a domain name.")
  }
  unique(domains)
}

brave_result_domains <- function(urls) {
  domains <- urltools::domain(urls)
  sub("^www\\.", "", sub("\\.$", "", domains))
}

brave_blocked_domains <- function(domains, blocked_domains) {
  suffixes <- paste0(".", blocked_domains)
  vapply(domains, function(host) {
    host %in% blocked_domains || any(endsWith(host, suffixes), na.rm = TRUE)
  }, logical(1))
}

brave_search_results <- function(response, scrape_attributes, blocked_domains) {
  results <- response$web$results
  links <- vapply(results, function(result) search_result_scalar(result$url), character(1))
  domains <- brave_result_domains(links)
  columns <- list(
    title = vapply(results, function(result) search_result_scalar(result$title), character(1)),
    link = links,
    displayLink = domains,
    snippet = vapply(results, function(result) search_result_scalar(result$description), character(1)),
    position = seq_along(links)
  )
  urls <- data.table::as.data.table(columns[c(scrape_attributes, "position")])
  if (length(blocked_domains) > 0L) {
    blocked <- brave_blocked_domains(domains, blocked_domains)
    urls <- urls[!blocked]
  }
  urls
}

search_result_scalar <- function(x) {
  if (is.null(x) || length(x) == 0) {
    return(NA_character_)
  }
  as.character(x[[1]])
}

#' @title Build Encoded Search Queries
#'
#' @description
#' Constructs URL‑encoded search queries from selected columns in a data frame
#' or data table. Missing and blank components are omitted. Each row must
#' contain at least one non-empty component.
#'
#' @param dat A `data.frame` or `data.table` containing the text variables used
#'   to assemble the search string.
#' @param selectCols Character vector of column names to include in the query.
#'   If `NULL`, all columns in `dat` are used.
#'
#' @return
#' A character vector of encoded search queries. The returned object includes an
#' attribute `"query_attr" = "built_encoded_query"` used for downstream checks.
#'
#' @export
#'
#' @examples
#' dat <- data.frame(
#'   company = "Statistik Austria",
#'   address = "Guglgasse 13, 1110 Wien"
#' )
#' dat$query <- buildQuery(dat, selectCols = c("company", "address"))
buildQuery <- function(dat, selectCols = NULL) {
  # check inputs
  if (!inherits(dat, "data.frame")) {
    rlang::abort("dat needs to be a data.frame or data.table")
  }
  if (is.null(selectCols)) {
    selectCols <- colnames(dat)
  }

  if (!is.character(selectCols)) {
    rlang::abort("selectCols needs to be a character vector")
  }

  if (anyNA(selectCols) || !all(selectCols %in% names(dat))) {
    rlang::abort("Not all elements of selectCols are column names in dat")
  }

  if (!length(selectCols)) {
    rlang::abort("Select at least one query column.")
  }
  if (anyDuplicated(names(dat)[names(dat) %in% selectCols])) {
    rlang::abort("Selected column names must be unique in `dat`.")
  }
  components <- lapply(unname(selectCols), function(column) {
    if (!is.atomic(dat[[column]]) || !is.null(dim(dat[[column]]))) {
      rlang::abort("Query components must be vectors of scalar values.")
    }
    value <- trimws(as.character(dat[[column]]))
    value[is.na(dat[[column]])] <- ""
    value
  })
  search_strings <- trimws(gsub("[[:space:]]+", " ", do.call(paste, components)))
  if (any(!nzchar(search_strings))) {
    rlang::abort("Every row must have a non-empty search query.")
  }
  q <- urltools::url_encode(search_strings)

  attr(q, "query_attr") <- "built_encoded_query"
  return(q)
}

#' @title Retrieve Brave Search Credentials
#'
#' @description
#' Reads Brave Search API credentials from the `SCRAPING_APIKEY_BRAVE`
#' environment variable.
#' @param credentials Optional named list with an API key to use in place of
#'   the environment variable. Use `key` or `SCRAPING_APIKEY_BRAVE` as the name.
#' @return
#' A named list with element `key`.
#'
#' @export
getBraveCreds <- function(credentials = list()) {
  if (!is.list(credentials)) {
    rlang::abort("'credentials' must be a named list.")
  }

  key <- credential_value(
    credentials = credentials,
    names = c(
      "key",
      "brave_key",
      "SCRAPING_APIKEY_BRAVE",
      "x_subscription_token"
    ),
    envname = "SCRAPING_APIKEY_BRAVE"
  )
  if (is.na(key)) {
    rlang::abort(
      "No Brave Search API key found. Set the 'SCRAPING_APIKEY_BRAVE' environment variable."
    )
  }

  invisible(list(key = key))
}

credential_value <- function(credentials, names, envname) {
  if (length(credentials) > 0) {
    nn <- tolower(names(credentials))
    idx <- match(tolower(names), nn, nomatch = 0)
    idx <- idx[idx > 0]
    if (length(idx) > 0) {
      key <- as.character(credentials[[idx[[1]]]])
      if (rlang::is_string(key) && nzchar(key)) {
        return(key)
      }
    }
  }

  value <- Sys.getenv(envname, unset = NA)
  if (is.na(value) || !nzchar(value)) {
    return(NA_character_)
  }
  value
}
