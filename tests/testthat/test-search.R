search_companies <- function() {
  dat <- data.table::data.table(
    company_id = 1:3,
    company_name = c(
      "Österreichische Bundesforste AG",
      "Burghauptmannschaft Österreich",
      "Bundesanstalt Statistik Österreich"
    ),
    company_address = c(
      "3002 Purkersdorf, Pummergasse 10-12",
      "1010 Wien, Hofburg, Schweizerhof",
      "1110 Wien, Guglgasse 13"
    )
  )
  dat[,
    query := buildQuery(.SD),
    .SDcols = c("company_name", "company_address")
  ]
  dat
}

expect_search_output <- function(result) {
  expect_s3_class(result, "data.table")
  expect_gt(nrow(result), 0)
  expect_true(all(
    c("company_id", "title", "link", "displayLink", "snippet", "position") %in%
      names(result)
  ))
  expect_true(any(nzchar(result$link)))
  expect_true(all(result$position >= 1))
}

test_that("buildQuery creates encoded search queries for company data", {
  dat <- search_companies()

  expect_equal(attr(dat$query, "query_attr"), "built_encoded_query")
  expect_equal(length(dat$query), 3)
  expect_true(any(grepl("%c3%96sterreich", dat$query, fixed = TRUE)))
})

test_that("buildQuery skips missing components and rejects empty queries", {
  dat <- data.frame(sep = c("  Firma   A ", NA, "C"), town = c("Wien", " Graz ", " "))
  query <- buildQuery(dat)
  expect_identical(attr(query, "query_attr"), "built_encoded_query")
  expect_identical(urltools::url_decode(query), c("Firma A Wien", "Graz", "C"))
  expect_error(buildQuery(dat, character()), "at least one")
  expect_error(buildQuery(dat, "sep"), "non-empty search query")
  expect_error(buildQuery(dat, "town"), "non-empty search query")
  expect_error(buildQuery(dat, "other"), "column names")
  dat$nested <- list("A", "B", "C")
  expect_error(buildQuery(dat, "nested"), "vectors of scalar")
})

test_that("invalid inputs cannot start a job or mask a failed company", {
  db <- tempfile(fileext = ".duckdb")
  on.exit(unlink(db), add = TRUE)
  cfg <- paramsBraveSearch(
    db_file = db, id_col = "id", query_col = "query", verbose = FALSE
  )
  dat <- data.frame(id = c("1", "2"), term = c("first", "second"))
  dat$query <- buildQuery(dat, "term")
  for (bad_id in c("1", NA_character_, "  ")) {
    dat$id[2] <- bad_id
    expect_error(searchURL(cfg, dat), "unique, non-missing, non-blank")
  }
  dat$id[2] <- "2"
  expect_error(searchURL(cfg, dat, query_col = "other"), "not a column")
  expect_error(searchURL(cfg, dat, query_col = "term"), "buildQuery")
  dat$query[2] <- "%20"
  expect_error(searchURL(cfg, dat), "non-empty search query")
  cfg$set("id_col", "position")
  dat$position <- dat$id
  expect_error(searchURL(cfg, dat), "conflicts")
  expect_false(file.exists(db))
})

test_that("searchURL keeps queries aligned with company IDs when resuming", {
  dat <- data.table::data.table(
    company_id = 1:3,
    company_name = c("Alpha", "Bravo", "Charlie")
  )
  dat[, query := buildQuery(.SD), .SDcols = "company_name"]

  calls <- character()
  local_mocked_bindings(
    getBraveCreds = function(credentials) list(key = "unused-test-key"),
    query_brave_search_api = function(query, creds, goggles, count, on_attempt) {
      calls <<- c(calls, query)
      list(web = list(results = list(list(
        url = paste0("https://", tolower(query), ".example/")
      ))))
    }
  )

  cfg <- paramsBraveSearch(
    id_col = "company_id",
    query_col = "query",
    scrape_attributes = "link",
    overwrite = FALSE,
    verbose = FALSE
  )
  output_file <- tempfile(fileext = ".csv")
  on.exit(unlink(c(output_file, paste0(output_file, ".duckdb"))), add = TRUE)
  data.table::fwrite(
    data.table::data.table(
      company_id = 1L,
      link = "https://alpha.example/",
      position = 1L
    ),
    output_file
  )

  result <- searchURL(
    cfg = cfg,
    dat = dat,
    file = output_file,
    query_col = "query"
  )

  expect_identical(calls, c("Bravo", "Charlie"))
  expect_identical(result$company_id, 1:3)
  expect_identical(
    result$link,
    c(
      "https://alpha.example/",
      "https://bravo.example/",
      "https://charlie.example/"
    )
  )
})

test_that("Brave search returns ranked business URL candidates", {
  skip_if_not(
    nzchar(Sys.getenv("SCRAPING_APIKEY_BRAVE")),
    "Brave Search API credentials are not configured"
  )

  cfg <- paramsBraveSearch(
    path = tempdir(),
    id_col = "company_id",
    query_col = "query",
    scrape_attributes = c("title", "link", "displayLink", "snippet"),
    verbose = FALSE
  )

  result <- searchURL(
    cfg = cfg,
    dat = search_companies(),
    file = NULL,
    query_col = "query"
  )

  expect_search_output(result)
})

test_that("Brave URL blacklists are converted to Goggles requests", {
  domains <- normalize_brave_blacklist(
    c(
      "https://WWW.Example.com:8443/path",
      "spam.test",
      "example.com./duplicate"
    )
  )

  expect_identical(domains, c("example.com", "spam.test"))
  goggles <- brave_blacklist_goggles(domains)
  goggle_lines <- strsplit(goggles, "\n", fixed = TRUE)[[1]]
  expect_true("! name: URL Blacklist" %in% goggle_lines)
  expect_true("$discard,site=example.com" %in% goggle_lines)
  expect_true("$discard,site=spam.test" %in% goggle_lines)
  expect_equal(sum(goggle_lines == "$discard,site=example.com"), 1L)

  params <- brave_search_params("Acme%20GmbH", goggles = goggles, count = 20L)
  expect_equal(params$q, "Acme GmbH")
  expect_equal(params$goggles, goggles)
  expect_identical(params$count, 20L)
  expect_error(normalize_brave_blacklist("example.com,site=spam.test"), "domain names")
})
