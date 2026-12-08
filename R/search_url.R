#' @title Search for Business URLs
#'
#' @description
#' Sends queries to the Brave Search API to identify URLs
#' associated with businesses. The function processes queries provided in a
#' data frame and returns link results together with positional information.
#'
#' @details
#' Set `SCRAPING_APIKEY_BRAVE` or supply credentials in the search configuration.
#'
#' @param cfg A [`cfg_search()`] configuration object containing API
#'   credentials and query-related settings.
#' @param dat A `data.frame` or `data.table` containing variables from which
#'   search queries were constructed.
#' @param file Optional CSV filename to which results will be written. If the
#'   file exists and `overwrite = FALSE` is set in `cfg`, searches with saved
#'   candidates or a confirmed empty result are skipped. The adjacent
#'   `<file>.no-results.rds` stores the IDs of successful searches without
#'   candidates. Keep the two files together when moving or copying a job.
#'   Defaults to the configured filename, resolved relative to the configured
#'   path.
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
  if (!identical(attr(dat[[query_col]], "query_attr"), "built_encoded_query")) {
    rlang::abort(glue::glue(
      "`{query_col}` was not constructed using buildQuery()"
    ))
  }

  ids <- dat[[id_col]]
  saved <- NULL
  no_results_file <- if (!is.null(file)) paste0(file, ".no-results.rds")
  no_result_ids <- ids[integer()]
  resume <- !params$overwrite && !is.null(file) && file.exists(file)
  has_no_results_file <- !is.null(no_results_file) && file.exists(no_results_file)
  if (resume) {
    saved <- read_search_candidates(file, id_col, ids)
    if (has_no_results_file) {
      no_result_ids <- readRDS(no_results_file)
    }
  }

  pending <- which(!ids %in% saved[[id_col]] & !ids %in% no_result_ids)
  empty_queries <- logical(length(pending))
  reset_no_results <- !resume && has_no_results_file
  save_progress <- function(results) {
    if (reset_no_results) {
      # Clear the old run's empty-result IDs before replacing its candidates.
      write_search_file(no_results_file, function(path) saveRDS(ids[integer()], path))
      reset_no_results <<- FALSE
    }
    write_search_file(file, function(path) data.table::fwrite(results, path))
    if (any(empty_queries)) {
      completed_empty <- unique(c(no_result_ids, ids[pending[empty_queries]]))
      write_search_file(no_results_file, function(path) saveRDS(completed_empty, path))
    }
  }

  if (length(pending) == 0L) {
    if (!is.null(saved) && nrow(saved) > 0L) {
      return(saved)
    }
    empty <- brave_search_results(NULL, params$scrape_attributes, character())
    empty[[id_col]] <- ids[integer()]
    if (!is.null(file) && !resume) {
      save_progress(empty)
    }
    return(empty)
  }

  if (params$verbose) {
    rlang::inform("Start sending queries...")
  }
  creds <- getBraveCreds(params$credentials)
  blocked_domains <- normalize_brave_blacklist(params$blacklisted_urls)
  goggles <- brave_blacklist_goggles(blocked_domains)
  started <- Sys.time()
  sent_at <- numeric(length(pending))
  output <- vector("list", length(pending) + 1L)
  if (!is.null(saved) && nrow(saved) > 0L) {
    output[[1L]] <- saved
  }
  last_save <- 0L

  for (q in seq_along(pending)) {
    rate_reset <- search_limit_reset(sent_at, q, params$max_query_rate, 100)
    daily_reset <- search_limit_reset(sent_at, q, params$max_queries, 86400)
    wait_time <- max(rate_reset, daily_reset) - as.numeric(Sys.time())
    if (wait_time > 0) {
      if (params$verbose) {
        rlang::inform(glue::glue(
          "Waiting {round(wait_time, 1)} seconds for the configured query limit."
        ))
      }
      Sys.sleep(wait_time)
    }
    sent_at[q] <- as.numeric(Sys.time())
    row <- pending[q]
    response <- withCallingHandlers(
      query_brave_search_api(
        query = dat[[query_col]][row],
        creds = creds,
        goggles = goggles,
        count = if (is.null(params$count)) 10L else params$count
      ),
      error = function(condition) {
        if (!is.null(file) && q - 1L > last_save) {
          save_progress(rbindlist(output, fill = TRUE, use.names = TRUE))
        }
      }
    )
    urls <- brave_search_results(
      response,
      params$scrape_attributes,
      blocked_domains
    )
    urls[[id_col]] <- rep(ids[row], nrow(urls))
    output[[q + 1L]] <- urls
    empty_queries[q] <- nrow(urls) == 0L

    if (params$verbose && params$print_every_n > 0 && q %% params$print_every_n == 0) {
      rlang::inform(glue::glue("Number of queries processed: {q}"))
    }

    if (!is.null(file) && q < length(pending) &&
      params$save_every_n > 0 && q %% params$save_every_n == 0) {
      save_progress(rbindlist(output, fill = TRUE, use.names = TRUE))
      last_save <- q
    }
  }

  if (params$verbose) {
    elapsed <- round(as.numeric(Sys.time() - started, units = "secs"), 1)
    rlang::inform(glue::glue("All queries processed in {elapsed} seconds."))
  }

  output <- rbindlist(output, fill = TRUE, use.names = TRUE)
  if (!is.null(file)) {
    if (params$verbose) {
      rlang::inform(glue::glue("Saving results as '{file}'."))
    }
    save_progress(output)
  }
  output
}

read_search_candidates <- function(file, id_col, ids) {
  id_type <- if (is.character(ids) || is.factor(ids)) list(character = id_col)
  candidates <- data.table::fread(file, colClasses = id_type)
  if (!id_col %in% names(candidates)) {
    rlang::abort(glue::glue("Saved search results do not contain `{id_col}`."))
  }

  # Older versions wrote an ID-only row for both empty responses and failures.
  if ("position" %in% names(candidates)) {
    return(candidates[!is.na(candidates[["position"]])])
  }
  links <- candidates[["link"]]
  candidates[!is.na(links) & nzchar(links)]
}

write_search_file <- function(file, write) {
  extension <- if (endsWith(file, ".gz")) ".gz" else ""
  staged <- tempfile(".search-", tmpdir = dirname(file), fileext = extension)
  on.exit(unlink(staged), add = TRUE)
  write(staged)
  fs::file_move(staged, file)
}

search_limit_reset <- function(sent_at, query_index, limit, window_seconds) {
  if (limit > 0 && query_index > limit) {
    return(sent_at[query_index - limit] + window_seconds)
  }
  -Inf
}

query_brave_search_api <- function(query, creds, goggles = NULL, count = 10L) {
  params <- brave_search_params(query, goggles, count)
  request <- httr2::request("https://api.search.brave.com/res/v1/web/search") |>
    httr2::req_headers(
      Accept = "application/json",
      "X-Subscription-Token" = creds$key,
      .redact = "X-Subscription-Token"
    ) |>
    httr2::req_timeout(30) |>
    httr2::req_retry(
      max_tries = 4,
      is_transient = function(response) {
        httr2::resp_status(response) == 429L &&
          identical(brave_error_code(response), "RATE_LIMITED")
      },
      after = brave_retry_after
    ) |>
    httr2::req_error(is_error = function(response) FALSE)

  if (is.null(goggles)) {
    params$text_decorations <- "false"
    request <- do.call(httr2::req_url_query, c(list(request), params))
  } else {
    request <- httr2::req_body_json(request, params)
  }

  response <- httr2::req_perform(request)
  status <- httr2::resp_status(response)
  if (status >= 400L) {
    code <- brave_error_code(response)
    detail <- if (is.null(code)) "" else paste0(" (", code, ")")
    rlang::abort(glue::glue("Brave Search API request failed with HTTP {status}{detail}"))
  }

  httr2::resp_body_json(response, simplifyVector = FALSE)
}

brave_search_params <- function(query, goggles = NULL, count = 10L) {
  params <- list(
    q = urltools::url_decode(as.character(query)),
    country = "AT",
    search_lang = "de",
    ui_lang = "de-AT",
    count = count,
    offset = 0,
    result_filter = "web",
    text_decorations = FALSE
  )
  if (!is.null(goggles)) {
    params$goggles <- goggles
  }
  params
}

brave_error_code <- function(response) {
  code <- tryCatch(
    httr2::resp_body_json(response, check_type = FALSE)$error$code,
    error = function(e) NULL
  )
  if (rlang::is_string(code) && grepl("^[A-Z][A-Z_0-9]{0,63}$", code)) {
    return(code)
  }
  NULL
}

brave_retry_after <- function(response) {
  header <- httr2::resp_header(response, "X-RateLimit-Reset", default = "")
  seconds <- suppressWarnings(as.numeric(sub(",.*$", "", header)))
  if (is.finite(seconds) && seconds >= 0) {
    return(seconds)
  }
  NA_real_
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
    suffixes <- paste0(".", blocked_domains)
    blocked <- vapply(domains, function(host) {
      host %in% blocked_domains || any(endsWith(host, suffixes), na.rm = TRUE)
    }, logical(1))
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
#' or data table. This function is typically used to prepare query strings for
#' search APIs.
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
  if (!data.table::is.data.table(dat)) {
    dat <- data.table::as.data.table(dat)
  }

  if (is.null(selectCols)) {
    selectCols <- colnames(dat)
  }

  if (!is.character(selectCols)) {
    rlang::abort("selectCols needs to be a character vector")
  }

  if (!all(selectCols %in% names(dat))) {
    rlang::abort("Not all elements of selectCols are column names in dat")
  }

  # build and return search query
  searchStrings <- dat[, do.call(paste, .SD), .SDcols = c(selectCols)]
  q <- urltools::url_encode(base::trimws(searchStrings))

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
