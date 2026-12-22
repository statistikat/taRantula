test_that("a DuckDB-only job reopens with ranked candidates and distinct empty outcomes", {
  path <- tempfile("brave-job-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  new_config <- function() {
    search_test_config(path, db_file = "job.duckdb", blacklisted_urls = "excluded.test")
  }
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    term <- req$body$data$q
    calls <<- c(calls, term)
    body <- switch(term,
      "No hits" = '{"web":{"results":[]}}',
      "Filtered" = '{"web":{"results":[{"url":"https://excluded.test/"}]}}',
      '{"web":{"results":[{"url":"https://excluded.test/"},{"url":"https://hit.test/"}]}}'
    )
    brave_test_response(body)
  })

  dat <- search_test_data(c("001", "002", "003"), c("Öko GmbH", "No hits", "Filtered"))
  hits <- searchURL(new_config(), dat)
  expect_identical(calls, dat$term)
  expect_identical(hits$id, "001")
  expect_identical(hits$position, 2L)
  expect_identical(hits$link, "https://hit.test/")

  job <- read_search_job(file.path(path, "job.duckdb"))
  expect_identical(job$queries$company_id, dat$id)
  expect_identical(job$queries$query_text, dat$term)
  expect_identical(job$queries$status, c("success", "no_hits", "all_filtered"))
  expect_equal(job$queries$raw_count, c(2L, 0L, 1L))
  expect_equal(job$queries$candidate_count, c(1L, 0L, 0L))
  expect_false(anyNA(job$queries[c("created_at", "updated_at")]))
  expect_equal(nrow(job$candidates), 1L)
  expect_equal(job$candidates$query_id, job$queries$query_id[1L])
  expect_equal(job$candidates$position, 2L)
  expect_equal(job$attempts$http_status, rep(200L, 3L))
  expect_false(any(grepl("private-test-token", unlist(job), fixed = TRUE)))

  calls <- character()
  reversed <- search_test_data(rev(dat$id), rev(dat$term))
  resumed <- new_config()
  resumed$set("credentials", list(key = "rotated-test-token"))
  resumed$set("max_query_rate", 50L)
  expect_equal(searchURL(resumed, reversed), hits)
  expect_length(calls, 0L)
})

test_that("resuming uses each company's query and effective search settings", {
  path <- tempfile("brave-versions-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  cfg <- search_test_config(path, file = "hits.csv", scrape_attributes = "link")
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    term <- if (httr2::req_get_method(req) == "POST") {
      req$body$data$q
    } else {
      httr2::url_parse(httr2::req_get_url(req))$query$q
    }
    calls <<- c(calls, term)
    brave_test_response(sprintf(
      '{"web":{"results":[{"url":"https://%s.test/","title":"%s"}]}}', term, term
    ))
  })

  original <- search_test_data(1:2, c("alpha", "beta"))
  corrected <- search_test_data(2:1, c("beta", "gamma"))
  searchURL(cfg, original)
  calls <- character()
  result <- searchURL(cfg, corrected)
  expect_identical(calls, "gamma")
  expect_identical(result$id, 2:1)
  expect_identical(result$link, c("https://beta.test/", "https://gamma.test/"))

  single <- search_test_data(1L, "gamma")
  cfg$set("count", 20L)
  expect_identical(searchURL(cfg, single)$id, 1L)
  cfg$set("scrape_attributes", c("title", "link"))
  expect_identical(searchURL(cfg, single)$title, "gamma")
  cfg$set("blacklisted_urls", "gamma.test")
  expect_equal(nrow(searchURL(cfg, single)), 0L)
  cfg$set("blacklisted_urls", "https://www.gamma.test/path")
  expect_equal(nrow(searchURL(cfg, single)), 0L)
  expect_identical(calls, rep("gamma", 4L))

  calls <- character()
  old_cfg <- search_test_config(path, file = "hits.csv", scrape_attributes = "link")
  restored <- searchURL(old_cfg, original)
  expect_length(calls, 0L)
  expect_identical(restored$link, c("https://alpha.test/", "https://beta.test/"))
  expect_equal(data.table::fread(file.path(path, "hits.csv")), restored)
  job <- read_search_job(file.path(path, "hits.csv.duckdb"))
  expect_equal(nrow(job$queries), 6L)
  expect_equal(length(unique(job$queries$settings)), 4L)
})

test_that("DuckDB retains each HTTP attempt across exhausted retries and recovery", {
  path <- tempfile("brave-attempts-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  cfg <- search_test_config(path, db_file = "job.duckdb")
  dat <- search_test_data(1:3, c("transient", "exhausted", "pending"))
  calls <- character()
  recovered <- FALSE
  # Mock below req_perform so httr2 runs its actual retry policy.
  local_mocked_bindings(
    req_perform1 = function(req, ...) {
      term <- httr2::url_parse(httr2::req_get_url(req))$query$q
      calls <<- c(calls, term)
      if (recovered || (term == "transient" && length(calls) == 2L)) {
        return(brave_test_response('{"web":{"results":[{"url":"https://hit.test/"}]}}'))
      }
      brave_test_response('{"error":{"code":"RATE_LIMITED"}}', 429L, list("X-RateLimit-Reset" = "0, 100"))
    },
    sys_sleep = function(...) NULL,
    .package = "httr2"
  )

  expect_error(searchURL(cfg, dat), "HTTP 429")
  expect_identical(calls, rep(dat$term, c(2L, 4L, 0L)))
  file <- file.path(path, "job.duckdb")
  before <- read_search_job(file)
  expect_identical(before$queries$status, c("success", "failed", "pending"))
  expect_equal(before$candidates$query_id, before$queries$query_id[1L])
  attempts <- before$attempts
  failed_id <- before$queries$query_id[2L]
  expect_equal(attempts$http_status[attempts$query_id == failed_id], rep(429L, 4L))
  expect_equal(sort(attempts$http_status), c(200L, rep(429L, 5L)))
  expect_identical(attempts$error_code[attempts$http_status == 429L], rep("RATE_LIMITED", 5L))
  expect_false(anyNA(attempts$attempted_at))

  calls <- character()
  recovered <- TRUE
  expect_identical(searchURL(cfg, dat)$id, 1:3)
  expect_identical(calls, c("exhausted", "pending"))
  after <- read_search_job(file)
  expect_identical(after$queries$status, rep("success", 3L))
  expect_equal(after$queries$query_id, before$queries$query_id)
  expect_equal(nrow(after$attempts), 8L)
  expect_equal(sum(after$attempts$query_id == failed_id), 5L)
  expect_equal(nrow(after$candidates), 3L)
})

test_that("a query and its candidates commit together or remain retryable", {
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  initialize_search_tables(con)
  DBI::dbExecute(con, "
    INSERT INTO search_queries (query_id, company_id, query_text, settings)
    VALUES ('q', '001', 'company', '{}')")
  urls <- data.table::data.table(link = "https://hit.test", position = 1L)

  # Force the status update to fail after the candidate insert.
  expect_error(save_search_result(con, "q", urls, raw_count = "invalid"))
  expect_identical(DBI::dbReadTable(con, "search_queries")$status, "pending")
  expect_equal(nrow(DBI::dbReadTable(con, "search_candidates")), 0L)

  save_search_result(con, "q", urls, raw_count = 1L)
  expect_identical(DBI::dbReadTable(con, "search_queries")$status, "success")
  expect_identical(DBI::dbReadTable(con, "search_candidates")$link, urls$link)
})

test_that("legacy checkpoints import once and retry incompatible or ambiguous results", {
  path <- tempfile("legacy-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  file <- file.path(path, "old.csv")
  data.table::fwrite(data.frame(
    id = c("001", "003", "003", "004"),
    link = c("https://saved.test", "https://sub.old.test", "https://partial.test", NA),
    position = c(1L, 1L, 2L, NA_integer_)
  ), file)
  saveRDS("002", paste0(file, ".no-results.rds"))
  cfg <- search_test_config(
    path, file = "old.csv", scrape_attributes = "link", blacklisted_urls = "old.test"
  )
  dat <- search_test_data(sprintf("%03d", 1:4), c("saved", "empty", "excluded", "unknown"))
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    calls <<- c(calls, req$body$data$q)
    brave_test_response('{"web":{"results":[{"url":"https://new.test"}]}}')
  })

  expect_error(searchURL(cfg, search_test_data("001", "saved")), "all saved IDs")
  hits <- searchURL(cfg, dat)
  expect_identical(calls, c("excluded", "unknown"))
  expect_identical(hits$id, c("001", "003", "004"))
  expect_identical(hits$link, c("https://saved.test", rep("https://new.test", 2L)))
  job <- read_search_job(paste0(file, ".duckdb"))
  expect_identical(job$queries$source, c("legacy", "legacy", "brave", "brave"))
  expect_identical(job$queries$status, c("success", "no_hits", "success", "success"))
  expect_equal(nrow(job$attempts), 2L)

  saveRDS("obsolete", paste0(file, ".no-results.rds"))
  calls <- character()
  expect_equal(searchURL(cfg, dat), hits)
  expect_length(calls, 0)
})

test_that("whole-number IDs match across numeric types and formatting settings", {
  path <- tempfile("numeric-ids-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  cfg <- search_test_config(path, file = "hits.csv", scrape_attributes = "link")
  data.table::fwrite(data.frame(
    id = c("100000", "2e+05"), link = c("https://old.test", "https://two.test")
  ), file.path(path, "hits.csv"))
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    brave_test_response('{"web":{"results":[]}}')
  })
  old <- options(scipen = -9)
  on.exit(options(old), add = TRUE)
  hits <- searchURL(cfg, search_test_data(c(100000, 200000), c("one", "two")))
  expect_identical(hits$id, c(100000, 200000))
  options(scipen = 20)
  expect_identical(searchURL(cfg, search_test_data(100000L, "one"))$id, 100000L)
  expect_identical(calls, 0L)
})

test_that("CSV aliases cannot replace the job database", {
  path <- tempfile("aliases-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  cfg <- search_test_config(path, db_file = "job.duckdb")
  dat <- search_test_data("001", "test")
  httr2::local_mocked_responses(function(req) brave_test_response('{"web":{"results":[]}}'))
  searchURL(cfg, dat)
  db <- file.path(path, "job.duckdb")
  expect_error(searchURL(cfg, dat, file = db), "different files")
  alias <- file.path(path, "alias.csv")
  if (suppressWarnings(file.symlink(db, alias))) {
    expect_error(searchURL(cfg, dat, file = alias), "different files")
  }
  expect_identical(read_search_job(db)$queries$status, "no_hits")
})
