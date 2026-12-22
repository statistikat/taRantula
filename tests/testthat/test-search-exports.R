test_that("a failed overwrite cannot revive old hits or old empty searches", {
  path <- tempfile("brave-overwrite-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  csv <- file.path(path, "results.csv")
  cfg <- search_test_config(path, file = basename(csv), scrape_attributes = "link")
  dat <- search_test_data(1:2, c("alpha", "beta"))
  run <- "initial"
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    name <- httr2::url_parse(httr2::req_get_url(req))$query$q
    calls <<- c(calls, name)
    if (run == "failure") {
      return(brave_test_response('{"error":{"code":"QUOTA_LIMITED"}}', 429L))
    }
    if (run == "initial" && name == "beta") {
      return(brave_test_response('{"web":{"results":[]}}'))
    }
    brave_test_response(sprintf(
      '{"web":{"results":[{"url":"https://%s.test/%s"}]}}', name, run
    ))
  })

  expect_identical(searchURL(cfg, dat)$link, "https://alpha.test/initial")
  cfg$set("overwrite", TRUE)
  calls <- character()
  run <- "failure"
  expect_error(searchURL(cfg, dat), "HTTP 429")
  expect_identical(calls, "alpha")
  expect_equal(nrow(data.table::fread(csv)), 0L)
  job <- read_search_job(paste0(csv, ".duckdb"))
  expect_identical(job$queries$status, c("failed", "pending"))
  expect_identical(job$attempts$http_status, 429L)
  expect_equal(nrow(job$candidates), 0L)

  cfg$set("overwrite", FALSE)
  calls <- character()
  run <- "resumed"
  result <- searchURL(cfg, dat)
  expect_identical(calls, dat$term)
  expect_identical(result$link, c("https://alpha.test/resumed", "https://beta.test/resumed"))
  expect_equal(data.table::fread(csv), result)
})

test_that("CSV checkpoints contain completed candidates and can be rebuilt from DuckDB", {
  path <- tempfile("brave-exports-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  csv <- file.path(path, "results.csv")
  cfg <- search_test_config(
    path, file = basename(csv), save_every_n = 1L, scrape_attributes = "link"
  )
  dat <- search_test_data(1:4, c("alpha", "empty", "beta", "gamma"))
  calls <- character()
  checkpoints <- list()
  httr2::local_mocked_responses(function(req) {
    name <- httr2::url_parse(httr2::req_get_url(req))$query$q
    if (length(calls)) {
      checkpoints[[name]] <<- data.table::fread(csv)
    }
    calls <<- c(calls, name)
    if (name == "empty") {
      return(brave_test_response('{"web":{"results":[]}}'))
    }
    brave_test_response(sprintf('{"web":{"results":[{"url":"https://%s.test/"}]}}', name))
  })

  result <- searchURL(cfg, dat)
  expect_identical(calls, dat$term)
  expect_identical(result$id, c(1L, 3L, 4L))
  expect_equal(checkpoints$empty, result[1L])
  expect_equal(checkpoints$beta, result[1L])
  expect_equal(checkpoints$gamma, result[1:2])
  expect_equal(data.table::fread(csv), result)

  calls <- character()
  unlink(csv)
  local_mocked_bindings(getBraveCreds = function(...) stop("unexpected credential lookup"))
  expect_false(file.exists(csv))
  expect_equal(searchURL(cfg, dat), result)
  expect_length(calls, 0L)
  expect_equal(data.table::fread(csv), result)

  cfg$set("overwrite", TRUE)
  expect_error(searchURL(cfg, dat), "unexpected credential lookup")
  cfg$set("overwrite", FALSE)
  expect_equal(searchURL(cfg, dat), result)
})
