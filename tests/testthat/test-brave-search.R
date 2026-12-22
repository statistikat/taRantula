test_that("Brave encodes GET and POST parameters and redacts its token", {
  requests <- list()
  httr2::local_mocked_responses(function(req) {
    requests <<- c(requests, list(req))
    brave_test_response('{"web":{"results":[]}}')
  })

  key <- "fake-brave-token"
  term <- "Öko %20 & C++"
  query <- buildQuery(data.frame(term = term), "term")
  goggles <- "$discard,site=example.com\n$discard,site=example.org"

  query_brave_search_api(query, creds = list(key = key), count = 7L)
  query_brave_search_api(query, creds = list(key = key), goggles = goggles, count = 7L)

  get_request <- requests[[1L]]
  get_params <- httr2::url_parse(get_request$url)$query
  expect_identical(httr2::req_get_method(get_request), "GET")
  expect_identical(get_params$q, term)
  expect_identical(get_params$count, "7")
  expect_identical(get_params$country, "AT")
  expect_identical(get_params$search_lang, "de")
  expect_identical(get_params$ui_lang, "de-AT")
  expect_identical(get_params$spellcheck, "true")
  expect_identical(get_params$offset, "0")
  expect_identical(get_params$text_decorations, "false")
  expect_null(get_params$goggles)

  post_request <- requests[[2L]]
  expect_identical(httr2::req_get_method(post_request), "POST")
  expect_identical(post_request$body$type, "json")
  expect_identical(post_request$body$data$q, term)
  expect_equal(post_request$body$data$count, 7L)
  expect_true(post_request$body$data$spellcheck)
  expect_identical(post_request$body$data$text_decorations, FALSE)
  expect_identical(post_request$body$data$goggles, goggles)

  headers <- httr2::req_get_headers(get_request, redacted = "reveal")
  expect_identical(headers[["X-Subscription-Token"]], key)
  request_log <- capture.output(print(get_request))
  expect_true(any(grepl("X-Subscription-Token: <REDACTED>", request_log, fixed = TRUE)))
  expect_false(any(grepl(key, request_log, fixed = TRUE)))
})

test_that("Brave retries short rate limits and surfaces quota and credential errors", {
  responses <- list(
    brave_test_response(
      '{"error":{"code":"RATE_LIMITED"}}',
      status = 429L,
      headers = list("X-RateLimit-Reset" = "2, 86400")
    ),
    brave_test_response('{"web":{"results":[]}}'),
    brave_test_response(
      '{"error":{"code":"QUOTA_LIMITED"}}',
      status = 429L,
      headers = list("X-RateLimit-Reset" = "2, 86400")
    ),
    brave_test_response(
      '{"error":{"code":"SUBSCRIPTION_TOKEN_INVALID"}}',
      status = 401L
    )
  )
  attempts <- 0L
  delays <- numeric()
  # Mock below req_perform() because its public response mock bypasses retries.
  local_mocked_bindings(
    req_perform1 = function(...) {
      attempts <<- attempts + 1L
      responses[[attempts]]
    },
    sys_sleep = function(delay, ...) {
      delays <<- c(delays, delay)
    },
    .package = "httr2"
  )

  creds <- list(key = "fake-brave-token")
  response <- query_brave_search_api("example", creds = creds)
  expect_identical(response$web$results, list())
  expect_identical(attempts, 2L)
  expect_equal(delays[delays > 0], 2)

  expect_error(
    query_brave_search_api("example", creds = creds),
    "Brave Search API request failed with HTTP 429 (QUOTA_LIMITED)",
    fixed = TRUE
  )
  expect_identical(attempts, 3L)

  expect_error(
    query_brave_search_api("example", creds = creds),
    "Brave Search API request failed with HTTP 401 (SUBSCRIPTION_TOKEN_INVALID)",
    fixed = TRUE
  )
  expect_identical(attempts, 4L)
  expect_equal(delays[delays > 0], 2)
})

test_that("searchURL preserves types and columns when there are no candidates", {
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    brave_test_response('{"query":{"more_results_available":false}}')
  })
  cfg <- paramsBraveSearch(
    id_col = "company_id",
    query_col = "query",
    scrape_attributes = c("title", "link"),
    credentials = list(key = "fake-brave-token"),
    verbose = FALSE
  )
  dat <- data.frame(company_id = 1L, company_name = "Acme")
  dat$query <- buildQuery(dat, "company_name")
  empty_dat <- data.frame(company_id = integer(), company_name = character())
  empty_dat$query <- buildQuery(empty_dat, "company_name")
  expected <- data.table::data.table(
    title = character(),
    link = character(),
    position = integer(),
    company_id = integer()
  )

  expect_equal(searchURL(cfg, empty_dat), expected)
  expect_identical(calls, 0L)
  expect_equal(searchURL(cfg, dat), expected)
  expect_identical(calls, 1L)
})

test_that("searchURL resumes after an exhausted rate limit without repeating zero hits", {
  path <- tempfile("brave-resume-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  cfg <- paramsBraveSearch(
    path = path,
    file = "candidates.csv",
    id_col = "company_id",
    query_col = "query",
    scrape_attributes = "link",
    save_every_n = 500L,
    credentials = list(key = "fake-brave-token"),
    verbose = FALSE
  )
  dat <- data.frame(company_id = 1:2, company_name = c("empty", "limited"))
  dat$query <- buildQuery(dat, "company_name")

  calls <- character()
  recovered <- FALSE
  local_mocked_bindings(
    req_perform1 = function(req, ...) {
      query <- httr2::url_parse(httr2::req_get_url(req))$query$q
      calls <<- c(calls, query)
      if (query == "empty") {
        return(brave_test_response('{"web":{"results":[]}}'))
      }
      if (recovered) {
        return(brave_test_response('{"web":{"results":[{"url":"https://limited.example/"}]}}'))
      }
      brave_test_response(
        '{"error":{"code":"RATE_LIMITED"}}',
        status = 429L,
        headers = list("X-RateLimit-Reset" = "1, 86400")
      )
    },
    sys_sleep = function(...) NULL,
    .package = "httr2"
  )

  expect_error(
    searchURL(cfg, dat),
    "Brave Search API request failed with HTTP 429 (RATE_LIMITED)",
    fixed = TRUE
  )
  expect_identical(calls, c("empty", rep("limited", 4L)))

  calls <- character()
  recovered <- TRUE
  result <- searchURL(cfg, dat)

  expect_identical(calls, "limited")
  expect_identical(result$company_id, 2L)
  expect_identical(result$link, "https://limited.example/")
  expect_equal(data.table::fread(file.path(path, "candidates.csv")), result)

  calls <- character()
  expect_equal(searchURL(cfg, dat), result)
  expect_length(calls, 0L)
})

test_that("searchURL retries saved IDs with ambiguous legacy placeholder rows", {
  path <- tempfile("brave-legacy-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  output_file <- file.path(path, "candidates.csv")
  data.table::fwrite(
    data.table::data.table(
      link = c("https://saved.example/", NA_character_),
      position = c(1L, NA_integer_),
      company_id = 1:2
    ),
    output_file
  )
  cfg <- paramsBraveSearch(
    path = path,
    file = "candidates.csv",
    id_col = "company_id",
    query_col = "query",
    scrape_attributes = "link",
    credentials = list(key = "fake-brave-token"),
    verbose = FALSE
  )
  dat <- data.frame(company_id = 1:2, company_name = c("saved", "placeholder"))
  dat$query <- buildQuery(dat, "company_name")

  calls <- character()
  httr2::local_mocked_responses(function(req) {
    calls <<- c(calls, httr2::url_parse(httr2::req_get_url(req))$query$q)
    brave_test_response('{"web":{"results":[]}}')
  })

  result <- searchURL(cfg, dat)
  expect_identical(calls, "placeholder")
  expect_identical(result$company_id, 1L)
  expect_equal(data.table::fread(output_file), result)

  calls <- character()
  expect_equal(searchURL(cfg, dat), result)
  expect_length(calls, 0L)
})

test_that("searchURL applies blacklist domains even if Brave returns them", {
  httr2::local_mocked_responses(function(req) {
    expect_equal(req$body$data$count, 4L)
    goggles <- req$body$data$goggles
    rules <- strsplit(goggles, "\n", fixed = TRUE)[[1L]]
    expect_identical(sum(rules == "$discard,site=example.test"), 1L)
    brave_test_response(paste0(
      '{"web":{"results":[',
      '{"url":"https://example.test/one"},',
      '{"url":"https://notexample.test/company"},',
      '{"url":"https://sub.example.test/two"},',
      '{"url":"https://example.org/company"}',
      ']}}'
    ))
  })
  output_file <- tempfile(fileext = ".csv")
  on.exit(unlink(c(output_file, paste0(output_file, ".duckdb"))), add = TRUE)
  cfg <- paramsBraveSearch(
    path = dirname(output_file),
    file = basename(output_file),
    id_col = "company_id",
    query_col = "query",
    count = 4L,
    scrape_attributes = c("link", "displayLink"),
    blacklisted_urls = c("https://WWW.Example.TEST/one", "example.test"),
    credentials = list(key = "fake-brave-token"),
    verbose = FALSE
  )
  dat <- data.frame(company_id = 1L, company_name = "Acme")
  dat$query <- buildQuery(dat, "company_name")

  result <- searchURL(cfg, dat)

  expect_identical(result$company_id, c(1L, 1L))
  expect_identical(result$displayLink, c("notexample.test", "example.org"))
  expect_identical(result$position, c(2L, 4L))
  expect_equal(data.table::fread(output_file), result)
})
