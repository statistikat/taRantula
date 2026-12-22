query_brave_search_api <- function(
  query,
  creds,
  goggles = NULL,
  count = 10L,
  on_attempt = NULL
) {
  if (is.null(on_attempt)) {
    on_attempt <- function(http_status, error_code) NULL
  }
  params <- brave_search_params(query, goggles, count)
  max_tries <- 4L
  retries <- 0L
  request <- httr2::request("https://api.search.brave.com/res/v1/web/search") |>
    httr2::req_headers(
      Accept = "application/json",
      "X-Subscription-Token" = creds$key,
      .redact = "X-Subscription-Token"
    ) |>
    httr2::req_timeout(30) |>
    httr2::req_retry(
      max_tries = max_tries,
      is_transient = function(response) {
        if (httr2::resp_status(response) != 429L ||
            !identical(brave_error_code(response), "RATE_LIMITED")) {
          return(FALSE)
        }
        # httr2 also calls this predicate on the last allowed attempt.
        # Log intermediate responses here and the final one after req_perform().
        retries <<- retries + 1L
        if (retries < max_tries) {
          on_attempt(429L, "RATE_LIMITED")
        }
        TRUE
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

  response <- withCallingHandlers(
    httr2::req_perform(request),
    httr2_failure = function(error) on_attempt(NA_integer_, "TRANSPORT_ERROR")
  )
  status <- httr2::resp_status(response)
  if (status < 200L || status >= 300L) {
    code <- brave_error_code(response)
    detail <- if (is.null(code)) "" else paste0(" (", code, ")")
    on_attempt(status, if (is.null(code)) "HTTP_ERROR" else code)
    rlang::abort(glue::glue("Brave Search API request failed with HTTP {status}{detail}"))
  }

  body <- tryCatch(
    httr2::resp_body_json(response, simplifyVector = FALSE),
    error = function(error) NULL
  )
  if (!valid_brave_response(body)) {
    on_attempt(status, "INVALID_RESPONSE")
    rlang::abort(glue::glue("Invalid Brave Search API response (HTTP {status})."))
  }
  on_attempt(status, NA_character_)
  body
}

valid_brave_response <- function(body) {
  if (!is.list(body) || !is.null(body[["error"]]) ||
      identical(body[["type"]], "ErrorResponse")) {
    return(FALSE)
  }

  web <- body[["web"]]
  if (is.null(web)) {
    # Brave can omit web results entirely when the query returned no matches.
    query <- body[["query"]]
    return(is.list(query) && identical(query[["more_results_available"]], FALSE))
  }
  if (!is.list(web)) {
    return(FALSE)
  }
  results <- web[["results"]]
  if (!is.list(results) || !is.null(names(results))) {
    return(FALSE)
  }

  all(vapply(results, function(result) {
    if (!is.list(result)) {
      return(FALSE)
    }
    for (field in c("title", "description")) {
      if (!is.null(result[[field]]) && !rlang::is_string(result[[field]])) {
        return(FALSE)
      }
    }
    url <- result[["url"]]
    if (!rlang::is_string(url) || !grepl("^https?://[^/]", url, ignore.case = TRUE)) {
      return(FALSE)
    }
    host <- tryCatch(httr2::url_parse(url)$hostname, error = function(error) NULL)
    rlang::is_string(host) && nzchar(host)
  }, logical(1)))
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
