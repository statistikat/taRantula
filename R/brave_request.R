brave_search_defaults <- function() {
  list(
    country = "AT", search_lang = "de", ui_lang = "de-AT",
    count = 10L, max_pages = 1L, spellcheck = TRUE,
    max_retries = 3L, timeout = 30
  )
}

# Supported Web Search codes in https://api-dashboard.search.brave.com/openapi.json
# (country, GeneralLanguage, MarketCodes). These are subsets of the ISO codes.
brave_locale_codes <- list(
  country = c(
    "AR", "AU", "AT", "BE", "BR", "CA", "CL", "DK", "FI", "FR", "DE", "GR", "HK",
    "IN", "ID", "IT", "JP", "KR", "MY", "MX", "NL", "NZ", "NO", "CN", "PL", "PT",
    "PH", "RU", "SA", "ZA", "ES", "SE", "CH", "TW", "TR", "GB", "US", "ALL"
  ),
  search_lang = c(
    "ar", "eu", "bn", "bg", "ca", "zh-hans", "zh-hant", "hr", "cs", "da", "nl",
    "en", "en-gb", "et", "fi", "fr", "gl", "de", "el", "gu", "he", "hi", "hu",
    "is", "it", "ja", "jp", "kn", "ko", "lv", "lt", "ms", "ml", "mr", "nb", "pl",
    "pt-br", "pt-pt", "pa", "ro", "ru", "sr", "sk", "sl", "es", "sv", "ta", "te",
    "th", "tr", "uk", "vi"
  ),
  ui_lang = c(
    "es-AR", "en-AU", "de-AT", "nl-BE", "fr-BE", "pt-BR", "en-CA", "fr-CA",
    "es-CL", "da-DK", "fi-FI", "fr-FR", "de-DE", "el-GR", "zh-HK", "en-IN",
    "en-ID", "it-IT", "ja-JP", "ko-KR", "en-MY", "es-MX", "nl-NL", "en-NZ",
    "no-NO", "zh-CN", "pl-PL", "en-PH", "ru-RU", "en-ZA", "es-ES", "sv-SE",
    "fr-CH", "de-CH", "zh-TW", "tr-TR", "en-GB", "en-US", "es-US"
  )
)

query_brave_search_api <- function(
  query,
  creds,
  goggles = NULL,
  count = config$count,
  on_attempt = NULL,
  config = brave_search_defaults(),
  offset = 0L
) {
  if (is.null(on_attempt)) {
    on_attempt <- function(http_status, error_code) NULL
  }
  params <- brave_search_params(query, goggles, count, config, offset)
  max_tries <- 1 + config$max_retries
  retries <- 0L
  request <- httr2::request("https://api.search.brave.com/res/v1/web/search") |>
    httr2::req_headers(
      Accept = "application/json",
      "X-Subscription-Token" = creds$key,
      .redact = "X-Subscription-Token"
    ) |>
    httr2::req_timeout(config$timeout) |>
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
    params$spellcheck <- if (params$spellcheck) "true" else "false"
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

  query <- body[["query"]]
  if (!is.null(query)) {
    if (!is.list(query)) return(FALSE)
    more <- query[["more_results_available"]]
    if (!is.null(more) && !rlang::is_bool(more)) return(FALSE)
  }
  web <- body[["web"]]
  if (is.null(web)) {
    # Brave can omit web results entirely when the query returned no matches.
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

brave_search_params <- function(
  query, goggles = NULL, count = config$count, config = brave_search_defaults(), offset = 0L
) {
  params <- list(
    q = urltools::url_decode(as.character(query)),
    country = config$country,
    search_lang = config$search_lang,
    ui_lang = config$ui_lang,
    count = as.integer(count),
    offset = offset,
    result_filter = "web",
    text_decorations = FALSE,
    spellcheck = config$spellcheck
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
