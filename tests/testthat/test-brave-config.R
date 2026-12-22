test_that("Brave defaults keep Austrian German searches and the original retry budget", {
  cfg <- paramsBraveSearch(verbose = FALSE)
  expect_identical(cfg$get("country"), "AT")
  expect_identical(cfg$get("search_lang"), "de")
  expect_identical(cfg$get("ui_lang"), "de-AT")
  expect_true(cfg$get("spellcheck"))
  expect_identical(cfg$get("max_pages"), 1L)
  expect_identical(cfg$get("max_retries"), 3L)
  expect_equal(cfg$get("timeout"), 30)
})

test_that("Brave options round-trip through YAML and accept constructor overrides", {
  file <- tempfile(fileext = ".yaml")
  on.exit(unlink(file), add = TRUE)
  options <- list(
    country = "ALL", search_lang = "zh-hans", ui_lang = "zh-CN",
    spellcheck = FALSE, max_pages = 10L, max_retries = 0L, timeout = 0.001
  )
  cfg <- do.call(paramsBraveSearch, c(options, list(verbose = FALSE)))
  expect_equal(cfg$show_config()[names(options)], options)
  cfg$export(file)
  expect_equal(yaml::read_yaml(file)[names(options)], options)
  restored <- paramsBraveSearch(file, verbose = FALSE)
  expect_equal(restored$show_config()[names(options)], options)

  yaml::write_yaml(list(country = "ZZ", max_pages = 11L, timeout = 2.5), file)
  expect_error(paramsBraveSearch(file, country = "US"), "max_pages")
  expect_error(paramsBraveSearch(file, max_pages = 2L), "country")
  overridden <- paramsBraveSearch(file, country = "US", max_pages = 2L, verbose = FALSE)
  expect_identical(overridden$get("country"), "US")
  expect_identical(overridden$get("max_pages"), 2L)
  expect_equal(overridden$get("timeout"), 2.5)
})

test_that("Brave options reject invalid codes, types and bounds without changing settings", {
  cfg <- paramsBraveSearch(verbose = FALSE)
  original <- cfg$show_config()
  invalid <- list(
    country = list("ZZ", "", NA_character_, 1, c("AT", "US")),
    search_lang = list("zz", "", NA_character_, 1, c("de", "en")),
    ui_lang = list("zz-ZZ", "", NA_character_, 1, c("de-AT", "en-US")),
    spellcheck = list(NA, "false", 1, c(TRUE, FALSE)),
    max_pages = list(0L, 11L, 1.5, Inf, NA_integer_, "2", 1:2),
    max_retries = list(-1L, 1.5, Inf, NA_integer_, "2", 1:2),
    timeout = list(0, 0.0009, -1, Inf, NaN, NA_real_, "30", 1:2)
  )
  for (field in names(invalid)) {
    for (value in invalid[[field]]) {
      expect_error(cfg$set(field, value), field)
    }
    expect_identical(cfg$get(field), original[[field]])
  }
})

test_that("Brave option updates validate the whole change before applying it", {
  cfg <- paramsBraveSearch(verbose = FALSE)
  cfg$set("max_retries", 0L)
  cfg$update(list(
    country = "US", search_lang = "en", ui_lang = "en-US",
    spellcheck = FALSE, max_pages = 10L, timeout = 1.25
  ))
  expect_identical(cfg$get("country"), "US")
  expect_identical(cfg$get("max_retries"), 0L)
  expect_false(cfg$get("spellcheck"))
  expect_equal(cfg$get("timeout"), 1.25)
  before <- cfg$show_config()
  expect_error(cfg$update(list(max_retries = 2L, ui_lang = "zz-ZZ")), "ui_lang")
  expect_identical(cfg$show_config(), before)
  expect_error(cfg$update(list(country = "AT", timeout = 0)), "timeout")
  expect_identical(cfg$show_config(), before)
})
