test_that("Brave options create distinct versions and preserve default DuckDB jobs", {
  path <- tempfile("brave-options-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  db <- file.path(path, "job.duckdb")
  dat <- search_test_data("001", "Acme")
  cfg <- search_test_config(path, db_file = db)
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    brave_test_response(sprintf(
      '{"query":{"more_results_available":false},"web":{"results":[{"url":"https://hit.test/%d"}]}}',
      calls
    ))
  })

  original <- searchURL(cfg, dat)
  # Freeze the settings serialization and identity written by db2c811.
  previous_settings <- paste0(
    '{"country":"AT","search_lang":"de","ui_lang":"de-AT","count":10,',
    '"offset":0,"result_filter":"web","text_decorations":false,',
    '"provider":"brave","id_col":"id","fields":["displayLink","link"]}'
  )
  previous <- read_search_job(db)$queries
  expect_identical(previous$settings, previous_settings)
  expect_identical(
    previous$query_id,
    "2e97f97f740479b906aec3e7bebd0671041d2cabf1ad57e501a50d86b12b5a3c"
  )

  # The first DuckDB version logged attempts before pagination was supported.
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), dbdir = db)
  tryCatch(
    DBI::dbExecute(con, "ALTER TABLE search_attempts DROP COLUMN IF EXISTS page_offset"),
    finally = DBI::dbDisconnect(con, shutdown = TRUE)
  )
  expect_equal(searchURL(cfg, dat), original)
  expect_identical(calls, 1L)
  expect_identical(read_search_job(db)$attempts$page_offset, 0L)

  changes <- list(
    country = "CH", search_lang = "fr", ui_lang = "en-US", max_pages = 2L,
    spellcheck = FALSE
  )
  for (option in names(changes)) {
    variant <- search_test_config(path, db_file = db)
    variant$set(option, changes[[option]])
    expected_calls <- calls + 1L
    hit <- searchURL(variant, dat)
    expect_identical(calls, expected_calls, info = option)
    expect_identical(hit$link, paste0("https://hit.test/", expected_calls), info = option)
    expect_equal(searchURL(variant, dat), hit, info = option)
    expect_identical(calls, expected_calls, info = option)
  }

  restored <- search_test_config(
    path, db_file = db, country = "AT", search_lang = "de",
    ui_lang = "de-AT", max_pages = 1L, spellcheck = TRUE
  )
  expect_equal(searchURL(restored, dat), original)
  restored$set("timeout", 15L)
  expect_equal(searchURL(restored, dat), original)
  restored$set("max_retries", 1L)
  expect_equal(searchURL(restored, dat), original)
  expect_identical(calls, 1L + length(changes))
  job <- read_search_job(db)
  expect_equal(length(unique(job$queries$settings)), calls)
  expect_equal(nrow(job$attempts), calls)
})

test_that("non-default Brave options invalidate legacy CSV hits and empty IDs", {
  path <- tempfile("brave-options-legacy-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  csv <- file.path(path, "hits.csv")
  data.table::fwrite(data.frame(id = "001", link = "https://old.test/", position = 1L), csv)
  saveRDS("002", paste0(csv, ".no-results.rds"))
  cfg <- search_test_config(path, file = "hits.csv", scrape_attributes = "link", country = "CH")
  dat <- search_test_data(c("001", "002"), c("alpha", "beta"))
  calls <- character()
  httr2::local_mocked_responses(function(req) {
    term <- httr2::url_parse(httr2::req_get_url(req))$query$q
    calls <<- c(calls, term)
    brave_test_response(sprintf('{"web":{"results":[{"url":"https://%s.test/"}]}}', term))
  })

  hits <- searchURL(cfg, dat)
  expect_identical(calls, dat$term)
  expect_identical(hits$link, c("https://alpha.test/", "https://beta.test/"))
  expect_identical(read_search_job(paste0(csv, ".duckdb"))$queries$source, rep("brave", 2L))
  calls <- character()
  expect_equal(searchURL(cfg, dat), hits)
  expect_length(calls, 0L)
})
