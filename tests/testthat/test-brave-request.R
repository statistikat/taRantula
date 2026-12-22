test_that("Brave reports each retry and its final outcome exactly once", {
  limited <- brave_test_response(
    '{"error":{"code":"RATE_LIMITED"}}', 429L, list("X-RateLimit-Reset" = "0, 3600")
  )
  success <- brave_test_response('{"web":{"results":[{"url":"https://example.test/"}]}}')
  # The public httr2 response mock bypasses req_retry().
  requests <- 0L
  local_mocked_bindings(
    req_perform1 = function(...) {
      requests <<- requests + 1L
      if (requests == 2L) success else limited
    },
    sys_sleep = function(...) NULL,
    .package = "httr2"
  )

  events <- list()
  record <- function(http_status, error_code) {
    events[[length(events) + 1L]] <<- list(http_status, error_code)
  }
  creds <- list(key = "test-key")
  query_brave_search_api("example", creds, on_attempt = record)
  expect_identical(events, list(list(429L, "RATE_LIMITED"), list(200L, NA_character_)))

  events <- list()
  expect_error(query_brave_search_api("example", creds, on_attempt = record), "HTTP 429")
  expect_identical(events, rep(list(list(429L, "RATE_LIMITED")), 4L))
  expect_identical(requests, 6L)
})

test_that("an invalid success body cannot complete a Brave search", {
  invalid <- c(
    "invalid JSON",
    "{}",
    '{"error":{"code":"QUOTA_LIMITED"}}',
    '{"query":{"more_results_available":true}}',
    '{"web":{}}',
    '{"web":{"results":{}}}',
    '{"web":{"results":[null]}}',
    '{"web":{"results":[{"title":"Missing URL"}]}}',
    '{"web":{"results":[{"url":"https://example.test/","description":["bad"]}]}}',
    '{"web":{"results":[{"url":"file:///tmp/private"}]}}',
    '{"web":{"results":[{"url":"https://example.test/"},{"url":"https://"}]}}'
  )
  httr2::local_mocked_responses(function(req) brave_test_response(payload))

  events <- list()
  record <- function(http_status, error_code) {
    events[[length(events) + 1L]] <<- list(http_status, error_code)
  }
  for (payload in invalid) {
    expect_error(
      query_brave_search_api("example", list(key = "test-key"), on_attempt = record),
      "Invalid Brave Search API response"
    )
  }
  expect_identical(events, rep(list(list(200L, "INVALID_RESPONSE")), length(invalid)))
})

test_that("Brave logs sanitized HTTP and transport failures", {
  events <- list()
  record <- function(http_status, error_code) {
    events[[length(events) + 1L]] <<- list(http_status, error_code)
  }
  creds <- list(key = "test-key")
  httr2::local_mocked_responses(function(req) {
    if (length(events) > 0L) {
      rlang::abort("Connection failed", class = "httr2_failure")
    }
    brave_test_response('{"error":{"code":"untrusted text","detail":"test-key"}}', 401L)
  })

  expect_error(query_brave_search_api("example", creds, on_attempt = record), "HTTP 401")
  expect_error(query_brave_search_api("example", creds, on_attempt = record), "Connection failed")
  expect_identical(events, list(list(401L, "HTTP_ERROR"), list(NA_integer_, "TRANSPORT_ERROR")))
})
