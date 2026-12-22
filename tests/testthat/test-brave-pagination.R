brave_page_response <- function(links, more) {
  results <- lapply(links, function(url) list(url = url))
  body <- list(web = list(results = results))
  if (!is.null(more)) {
    body$query <- list(more_results_available = more)
  }
  brave_test_response(jsonlite::toJSON(body, auto_unbox = TRUE))
}

test_that("Brave sends locale and spellcheck options on every GET and Goggles POST page", {
  cfg <- search_test_config(
    tempdir(), count = 2L, max_pages = 3L, country = "FR",
    search_lang = "fr", ui_lang = "fr-FR", spellcheck = FALSE
  )
  dat <- search_test_data(1L, "Paris")
  # A short first page still has a successor. Goggles leaves no new URLs on page two.
  pages <- list(
    "https://hit.test/one",
    c("https://hit.test/one", "https://excluded.test/"),
    c("https://excluded.test/", "https://hit.test/two")
  )
  requests <- list()
  httr2::local_mocked_responses(function(req) {
    requests <<- c(requests, list(req))
    brave_page_response(pages[[length(requests)]], more = TRUE)
  })

  common <- list(q = "Paris", country = "FR", search_lang = "fr", ui_lang = "fr-FR")
  expected <- c(common, list(count = "2", spellcheck = "false", text_decorations = "false"))
  get_hits <- searchURL(cfg, dat)
  expect_identical(get_hits$position, c(1L, 4L, 6L))
  expect_length(requests, 3L)
  for (i in seq_along(requests)) {
    req <- requests[[i]]
    expect_identical(httr2::req_get_method(req), "GET")
    params <- httr2::url_parse(httr2::req_get_url(req))$query
    expect_identical(params$offset, as.character(i - 1L))
    expect_identical(params[names(expected)], expected)
  }

  requests <- list()
  cfg$set("blacklisted_urls", "excluded.test")
  expected <- c(common, list(spellcheck = FALSE, text_decorations = FALSE))
  post_hits <- searchURL(cfg, dat)
  expect_identical(post_hits$link, c("https://hit.test/one", "https://hit.test/two"))
  expect_identical(post_hits$position, c(1L, 6L))
  expect_length(requests, 3L)
  for (i in seq_along(requests)) {
    req <- requests[[i]]
    expect_identical(httr2::req_get_method(req), "POST")
    params <- req$body$data
    expect_match(params$goggles, "$discard,site=excluded.test", fixed = TRUE)
    expect_equal(params$offset, i - 1L)
    expect_equal(params$count, 2L)
    expect_identical(params[names(expected)], expected)
  }

  # Distinct links on the same host survive even when URLs are omitted from the output.
  requests <- list()
  cfg$set("scrape_attributes", "displayLink")
  expect_equal(searchURL(cfg, dat), post_hits[, .(displayLink, position, id)])
})

test_that("pagination stops on a false or absent continuation flag or an empty page", {
  cfg <- search_test_config(tempdir(), count = 2L, max_pages = 3L)
  dat <- search_test_data(1:3, c("last", "absent", "empty"))
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    params <- httr2::url_parse(httr2::req_get_url(req))$query
    calls <<- c(calls, paste(params$q, params$offset))
    if (params$offset == "0") {
      return(brave_page_response("https://hit.test/one", more = TRUE))
    }
    switch(params$q,
      last = brave_page_response("https://hit.test/two", more = FALSE),
      absent = brave_page_response("https://hit.test/two", more = NULL),
      empty = brave_page_response(character(), more = TRUE)
    )
  })

  hits <- searchURL(cfg, dat)
  expect_identical(calls, c("last 0", "last 1", "absent 0", "absent 1", "empty 0", "empty 1"))
  expect_identical(hits$id, c(1L, 1L, 2L, 2L, 3L))
  expect_identical(hits$position, c(1L, 3L, 1L, 3L, 1L))
})

test_that("follow-up pages share the job's rate limits across companies", {
  cfg <- search_test_config(tempdir(), max_pages = 2L, max_query_rate = 1L, max_queries = 3L)
  dat <- search_test_data(1:2, c("one", "two"))
  slots <- integer()
  windows <- numeric()
  local_mocked_bindings(
    search_limit_reset = function(sent_at, query_index, limit, window_seconds) {
      slots <<- c(slots, query_index)
      windows <<- c(windows, window_seconds)
      -Inf
    }
  )
  httr2::local_mocked_responses(function(req) {
    brave_page_response("https://hit.test/", more = TRUE)
  })

  hits <- searchURL(cfg, dat)
  expect_identical(hits$id, 1:2)
  expect_identical(slots, rep(1:4, each = 2L))
  expect_equal(windows, rep(c(100, 86400), 4L))
})

test_that("a later page failure logs each attempt and resumes the entire failed company", {
  path <- tempfile("brave-pages-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  file <- file.path(path, "hits.csv")
  cfg <- search_test_config(path, file = basename(file), count = 2L, max_pages = 3L)
  dat <- search_test_data(1:2, c("done", "retry"))
  calls <- character()
  recovered <- FALSE
  # Mock below req_perform so httr2 executes its retry policy.
  local_mocked_bindings(
    req_perform1 = function(req, ...) {
      params <- httr2::url_parse(httr2::req_get_url(req))$query
      calls <<- c(calls, paste(params$q, params$offset))
      if (params$q == "done") {
        return(brave_page_response("https://done.test/", more = FALSE))
      }
      if (params$offset == "0") {
        link <- if (recovered) "https://retry.test/one" else "https://retry.test/stale"
        return(brave_page_response(link, more = TRUE))
      }
      if (recovered) {
        return(brave_page_response("https://retry.test/two", more = FALSE))
      }
      brave_test_response(
        '{"error":{"code":"RATE_LIMITED"}}', 429L, list("X-RateLimit-Reset" = "0, 100")
      )
    },
    sys_sleep = function(...) NULL,
    .package = "httr2"
  )

  expect_error(searchURL(cfg, dat), "HTTP 429")
  expect_identical(calls, c("done 0", "retry 0", rep("retry 1", 4L)))
  before <- read_search_job(paste0(file, ".duckdb"))
  expect_identical(before$queries$status, c("success", "failed"))
  expect_identical(before$candidates$link, "https://done.test/")
  expect_identical(data.table::fread(file)$link, "https://done.test/")
  attempts <- before$attempts
  expect_equal(nrow(attempts), 6L)
  expect_equal(attempts$page_offset[attempts$http_status == 200L], c(0L, 0L))
  failures <- attempts[attempts$http_status == 429L, ]
  expect_equal(failures$page_offset, rep(1L, 4L))
  expect_identical(failures$query_id, rep(before$queries$query_id[2L], 4L))
  expect_identical(failures$error_code, rep("RATE_LIMITED", 4L))

  calls <- character()
  recovered <- TRUE
  hits <- searchURL(cfg, dat)
  expect_identical(calls, c("retry 0", "retry 1"))
  expect_identical(
    hits$link, c("https://done.test/", "https://retry.test/one", "https://retry.test/two")
  )
  expect_equal(data.table::fread(file), hits)
  after <- read_search_job(paste0(file, ".duckdb"))
  expect_identical(after$queries$status, c("success", "success"))
  expect_equal(after$queries$query_id, before$queries$query_id)
  expect_equal(nrow(after$candidates), 3L)
  expect_equal(after$queries$raw_count, c(1L, 2L))
  attempts <- after$attempts
  expect_equal(nrow(attempts), 8L)
  expect_equal(sort(attempts$page_offset[attempts$http_status == 200L]), c(0L, 0L, 0L, 1L))
})
