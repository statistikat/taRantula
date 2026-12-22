brave_test_response <- function(body, status = 200L, headers = list()) {
  httr2::response(
    status_code = status,
    headers = c(list("Content-Type" = "application/json"), headers),
    body = charToRaw(body)
  )
}

search_test_data <- function(ids, terms) {
  dat <- data.frame(id = ids, term = terms)
  dat$query <- buildQuery(dat, "term")
  dat
}

search_test_config <- function(path, ...) {
  paramsBraveSearch(
    path = path, id_col = "id", query_col = "query",
    credentials = list(key = "private-test-token"), verbose = FALSE, ...
  )
}

read_search_job <- function(file) {
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), dbdir = file, read_only = TRUE)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  list(
    queries = DBI::dbGetQuery(con, "SELECT * FROM search_queries ORDER BY company_id"),
    attempts = DBI::dbReadTable(con, "search_attempts"),
    candidates = DBI::dbReadTable(con, "search_candidates")
  )
}
