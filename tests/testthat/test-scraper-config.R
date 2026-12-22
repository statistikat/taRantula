test_that("cfg_scraper R6 configuration and validation works", {
  # Initialization and Defaults
  cfg <- paramsScraper()
  expect_true(inherits(cfg, "cfg_scraper"))

  expect_equal(cfg$get("project"), "my-project")
  expect_equal(cfg$get("selenium$port"), 4444L)
  expect_length(cfg$get("urls"), 0)

  # Programmatic Overrides via $set
  td <- tempdir()
  cfg$set("project", "test-proj")
  cfg$set("base_dir", td)

  expect_equal(cfg$get("project"), "test-proj")
  expect_equal(cfg$get("base_dir"), td)

  # Nested Updates (Testing your $path implementation)
  cfg$set("selenium$host", "remote-hub")
  cfg$set("selenium$port", 5555L)
  cfg$set("robots$check", FALSE)

  expect_equal(cfg$get("selenium$host"), "remote-hub")
  expect_equal(cfg$get("selenium$port"), 5555L)
  expect_false(cfg$get("robots$check"))

  # Validation: Top-level keys
  expect_error(cfg$set("invalid_key", 123), "is not a valid parameter")
  expect_error(cfg$set("project", 123), "must be a non-empty string")
  expect_error(cfg$set("base_dir", "non/existent/path/xyz"), "is not an existing directory")

  # Validation: Nested keys (Testing your .set_in logic)
  # This ensures that updating a nested value still triggers the parent's validation
  expect_error(cfg$set("selenium$port", 99999), "must be <= 65535")
  expect_error(cfg$set("selenium$browser", "firefox"), "must be one of 'chrome'")
  expect_error(cfg$set("robots$workers", -1), "must be >= 1")

  # Mass update via $update
  cfg$update(list(
    project = "mass-update",
    selenium = list(workers = 10L)
  ))
  expect_equal(cfg$get("project"), "mass-update")
  expect_equal(cfg$get("selenium$workers"), 10L)
  # Ensure other nested values weren't wiped by the update (modifyList check)
  expect_equal(cfg$get("selenium$host"), "remote-hub")
})

test_that("cfg_search specific validation works", {
  original_key <- Sys.getenv("SCRAPING_APIKEY_BRAVE", unset = NA_character_)
  on.exit({
    if (is.na(original_key)) {
      Sys.unsetenv("SCRAPING_APIKEY_BRAVE")
    } else {
      Sys.setenv(SCRAPING_APIKEY_BRAVE = original_key)
    }
  })

  Sys.setenv(SCRAPING_APIKEY_BRAVE = "mybraveAPIKey")

  bcfg <- paramsBraveSearch(path = tempdir())
  expect_equal(bcfg$get("max_queries"), 10000L)
  expect_equal(bcfg$get("count"), 10L)
  expect_equal(bcfg$get("provider"), "brave")
  expect_identical(bcfg$get("credentials"), list())
  expect_identical(getBraveCreds()$key, "mybraveAPIKey")
  expect_null(bcfg$get("blacklisted_urls"))
  expect_silent(bcfg_quiet <- paramsBraveSearch(path = tempdir(), verbose = FALSE))
  expect_equal(bcfg_quiet$get("provider"), "brave")
  bcfg_blacklist <- paramsBraveSearch(
    path = tempdir(),
    count = 20,
    blacklisted_urls = c("example.com", "https://spam.test/page"),
    verbose = FALSE
  )
  expect_equal(bcfg_blacklist$get("count"), 20L)
  expect_equal(
    bcfg_blacklist$get("blacklisted_urls"),
    c("example.com", "https://spam.test/page")
  )

  bcfg_explicit <- paramsBraveSearch(credentials = list(key = "explicit-key"))
  expect_identical(getBraveCreds(bcfg_explicit$get("credentials"))$key, "explicit-key")
  expect_identical(Sys.getenv("SCRAPING_APIKEY_BRAVE"), "mybraveAPIKey")

  expect_error(bcfg$set("scrape_attributes", "invalid_attr"))
  bcfg$set("scrape_attributes", c("title", "link"))
  expect_equal(bcfg$get("scrape_attributes"), c("title", "link"))

  expect_error(bcfg$set("max_query_rate", -5))
  expect_error(bcfg$set("provider", "google"), "must be one of 'brave'")
  expect_error(bcfg$set("blacklisted_urls", 1))
  expect_error(paramsBraveSearch(count = 0), "must be >= 1")
  expect_error(paramsBraveSearch(count = 21), "must be <= 20")
  expect_error(paramsBraveSearch(count = 1.5), "must be an integerish number")

  config_file <- tempfile(fileext = ".yaml")
  on.exit(unlink(config_file), add = TRUE)
  yaml::write_yaml(list(count = 5), config_file)
  expect_equal(paramsBraveSearch(config_file, verbose = FALSE)$get("count"), 5)
  yaml::write_yaml(list(count = 25), config_file)
  expect_error(paramsBraveSearch(config_file, verbose = FALSE), "must be <= 20")
  yaml::write_yaml(list(provider = "google"), config_file)
  expect_error(paramsBraveSearch(config_file, verbose = FALSE), "must be one of 'brave'")
})

test_that("Brave search validates YAML settings and respects path precedence", {
  path <- tempfile("brave-config-")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  config_file <- file.path(path, "search.yaml")
  expect_error(paramsBraveSearch(config_file), "existing YAML file")
  writeLines("- bad\n- settings", config_file)
  expect_error(paramsBraveSearch(config_file), "mapping")

  yaml::write_yaml(list(
    path = path, file = "hits.csv", db_file = "progress.duckdb",
    query_col = "query", max_query_rate = 25L
  ), config_file)
  cfg <- paramsBraveSearch(config_file, verbose = FALSE)
  expect_identical(cfg$get("path"), path)
  expect_identical(cfg$get("file"), "hits.csv")
  expect_identical(cfg$get("db_file"), "progress.duckdb")
  expect_identical(cfg$get("max_query_rate"), 25L)
  override <- paramsBraveSearch(config_file, path = tempdir(), file = NULL, verbose = FALSE)
  expect_identical(override$get("path"), tempdir())
  expect_null(override$get("file"))

  yaml::write_yaml(list(max_query_rate = -1L), config_file)
  expect_error(paramsBraveSearch(config_file), "max_query_rate")
  override <- paramsBraveSearch(config_file, max_query_rate = 0, verbose = FALSE)
  expect_equal(override$get("max_query_rate"), 0)
  yaml::write_yaml(list(scrape_attributes = "unknown"), config_file)
  expect_error(paramsBraveSearch(config_file), "scrape_attributes")
  yaml::write_yaml(list(misspelled = "unknown"), config_file)
  expect_error(paramsBraveSearch(config_file), "misspelled")
})

test_that("Brave credentials stay out of printed and exported settings", {
  config_file <- tempfile(fileext = ".yaml")
  on.exit(unlink(config_file), add = TRUE)
  dummy <- "fake-config-credential"
  yaml::write_yaml(list(credentials = list(brave_key = dummy)), config_file)
  cfg <- paramsBraveSearch(config_file, verbose = FALSE)
  expect_identical(cfg$get("credentials$brave_key"), dummy)
  expect_identical(cfg$show_config()$credentials, list())
  expect_false(any(grepl(dummy, capture.output(print(cfg)), fixed = TRUE)))

  cfg$export(config_file)
  expect_false(any(grepl(dummy, readLines(config_file), fixed = TRUE)))
  reloaded <- paramsBraveSearch(config_file, verbose = FALSE)
  expect_identical(reloaded$get("credentials"), list())
  expect_identical(cfg$get("credentials$brave_key"), dummy)
  reloaded$set("file", "hits.csv")
  reloaded$set("file", NULL)
  reloaded$update(list(query_col = "query", db_file = "search.duckdb"))
  reloaded$update(list(db_file = NULL))
  expect_null(reloaded$get("file"))
  expect_null(reloaded$get("db_file"))
  expect_identical(reloaded$get("query_col"), "query")
  expect_null(reloaded$get("blacklisted_urls"))
  reloaded$set("blacklisted_urls", character())
  reloaded$export(config_file)
  expect_identical(paramsBraveSearch(config_file, verbose = FALSE)$get("blacklisted_urls"), character())
  reloaded$write_defaults(config_file)
  expect_identical(paramsBraveSearch(config_file, verbose = FALSE)$get("path"), tempdir())
})

test_that("Brave settings require scalar filenames, column names and valid fields", {
  cfg <- paramsBraveSearch(verbose = FALSE)
  for (field in c("file", "db_file", "id_col", "query_col")) {
    expect_error(cfg$set(field, c("one", "two")), field)
    expect_error(cfg$set(field, "  "), field)
    expect_error(cfg$set(field, NA_character_), field)
  }
  expect_error(cfg$set("id_col", NULL), "id_col")
  expect_error(cfg$set("scrape_attributes", character()), "scrape_attributes")
  expect_error(cfg$set("scrape_attributes", c("title", "title")), "duplicates")
  expect_error(cfg$set("max_query_rate", Inf), "max_query_rate")
  expect_error(cfg$set("overwrite", NA), "overwrite")
  expect_error(cfg$set("credentials", list(key = "  ")), "credentials")
  expect_error(cfg$set("credentials", list(key = c("one", "two"))), "credentials")
  expect_error(cfg$set("credentials", list(wrong_name = "fake")), "credentials")
  expect_identical(cfg$get("credentials"), list())
})

test_that("YAML export and round-trip loading works", {
  td <- tempdir()
  yaml_path <- file.path(td, "test_config.yaml")

  # 1. Setup a config with non-default nested values
  cfg <- paramsScraper(base_dir = td)
  cfg$set("selenium$port", 5555L)
  cfg$set("selenium$ecaps$args", c("--headless", "--no-sandbox", "--custom-flag"))

  # 2. Export to YAML
  cfg$export(yaml_path)
  expect_true(file.exists(yaml_path))

  # 3. Load into a new object and verify
  # Pass the file to initialize via the config_file argument
  cfg_new <- paramsScraper(config_file = yaml_path, base_dir = td)

  expect_equal(cfg_new$get("selenium$port"), 5555L)
  expect_contains(cfg_new$get("selenium$ecaps$args"), "--custom-flag")

  # 4. Check that defaults for other keys were preserved during YAML load
  # (Verifying modifyList behavior)
  expect_equal(cfg_new$get("selenium$browser"), "chrome")

  if (file.exists(yaml_path)) file.remove(yaml_path)
})

test_that("Complex nested list validation works", {
  cfg <- paramsScraper()

  # Test that providing a partial list to a top-level key works
  # because your .validate uses modifyList with defaults
  new_robots <- list(workers = 5L)
  cfg$set("robots", new_robots)

  expect_equal(cfg$get("robots$workers"), 5L)
  expect_equal(cfg$get("robots$check"), TRUE) # Should still be default

  # Test that invalid types inside a nested list are caught during top-level set
  expect_error(
    cfg$set("robots", list(check = "not_a_boolean")),
    "must be TRUE/FALSE"
  )
})

test_that("Path splitting and validation works", {
  cfg <- paramsScraper()

  # Test $ syntax
  cfg$set("selenium$host", "test-host")
  expect_equal(cfg$get("selenium$host"), "test-host")

  # Test character vector syntax
  cfg$set(c("selenium", "host"), "vector-host")
  expect_equal(cfg$get(c("selenium", "host")), "vector-host")

  # Test that dot-syntax is blocked per your .validate_path_syntax
  expect_error(cfg$get("selenium.host"), "must not use dot-syntax")
  expect_error(cfg$set("selenium.host", "error"), "must not use dot-syntax")
})
