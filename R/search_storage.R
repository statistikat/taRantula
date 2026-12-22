# Each search database belongs to one job. CSV files are candidate exports.
search_database_path <- function(params, file) {
  path <- params$db_file
  if (is.null(path)) {
    if (is.null(file)) {
      return(":memory:")
    }
    path <- paste0(file, ".duckdb")
  } else if (!fs::is_absolute_path(path)) {
    path <- file.path(params$path, path)
  }

  for (target in c(file, path)) {
    if (dir.exists(target) || !dir.exists(dirname(target))) {
      rlang::abort(glue::glue("Invalid search output path: {target}"))
    }
  }
  if (!is.null(file)) {
    csv <- file.path(fs::path_real(dirname(file)), basename(file))
    db <- file.path(fs::path_real(dirname(path)), basename(path))
    if (csv %in% c(db, paste0(db, ".wal"))) {
      rlang::abort("`db_file` and `file` must point to different files.")
    }
  }
  path
}

# Check existing aliases after DuckDB creates its file, including symlinks,
# hard links and case-only differences on case-insensitive file systems.
check_search_outputs <- function(file, db_file) {
  if (!is.null(file) && file.exists(file)) {
    info <- fs::file_info(c(file, db_file), follow = TRUE)
    if (isTRUE(info$device_id[1] == info$device_id[2] && info$inode[1] == info$inode[2])) {
      rlang::abort("`db_file` and `file` must point to different files.")
    }
  }
}

# Keep whole-number IDs stable across integer/double imports and scipen settings.
# Character IDs, including any leading zeroes, are always preserved verbatim.
search_id_text <- function(ids) {
  text <- as.character(ids)
  if (is.double(ids) && !is.object(ids)) {
    whole <- is.finite(ids) & ids == trunc(ids)
    text[whole] <- sprintf("%.0f", ids[whole])
  }
  text
}

initialize_search_tables <- function(con) {
  DBI::dbExecute(con, "
    CREATE TABLE IF NOT EXISTS search_queries (
      query_id VARCHAR PRIMARY KEY,
      company_id VARCHAR NOT NULL,
      query_text VARCHAR NOT NULL,
      settings VARCHAR NOT NULL,
      status VARCHAR NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'success', 'no_hits', 'all_filtered', 'failed')),
      raw_count INTEGER,
      candidate_count INTEGER,
      source VARCHAR NOT NULL DEFAULT 'brave',
      created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
    )")
  DBI::dbExecute(con, "
    CREATE TABLE IF NOT EXISTS search_attempts (
      query_id VARCHAR NOT NULL,
      attempted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
      http_status INTEGER,
      error_code VARCHAR,
      page_offset INTEGER DEFAULT 0
    )")
  # Databases created before pagination contain only first-page attempts.
  if (!"page_offset" %in% DBI::dbListFields(con, "search_attempts")) {
    DBI::dbExecute(con, "ALTER TABLE search_attempts ADD COLUMN page_offset INTEGER DEFAULT 0")
  }
  DBI::dbExecute(con, "
    CREATE TABLE IF NOT EXISTS search_candidates (
      query_id VARCHAR NOT NULL,
      position INTEGER NOT NULL,
      title VARCHAR,
      link VARCHAR,
      displayLink VARCHAR,
      snippet VARCHAR,
      PRIMARY KEY (query_id, position)
    )")
}

prepare_search <- function(con, ids, queries, params, goggles, file, credentials) {
  # Derive the identity from exactly the result-affecting request parameters.
  # Scheduling options and the subscription token never enter the database.
  settings <- brave_search_params("", goggles, config = params)
  settings$q <- NULL
  # Preserve the identity of existing single-page jobs. Brave previously
  # applied spellcheck by default and the client only fetched offset zero.
  if (settings$spellcheck) settings$spellcheck <- NULL
  if (params$max_pages > 1L) settings$max_pages <- as.integer(params$max_pages)
  settings$provider <- params$provider
  settings$id_col <- params$id_col
  settings$fields <- sort(params$scrape_attributes, method = "radix")
  settings_json <- as.character(jsonlite::toJSON(settings, auto_unbox = TRUE))

  input <- data.frame(
    row_no = seq_along(ids),
    company_id = search_id_text(ids),
    query_text = urltools::url_decode(queries)
  )
  DBI::dbWriteTable(con, "search_input", input, temporary = TRUE)
  DBI::dbExecute(con, "
    CREATE TEMP TABLE active_queries AS
    SELECT *, sha256(sha256(company_id) || sha256(query_text) || sha256(?)) AS query_id
    FROM search_input", params = list(settings_json))

  DBI::dbWithTransaction(con, {
    first_run <- !DBI::dbExistsTable(con, "search_queries")
    initialize_search_tables(con)
    if (params$overwrite) {
      DBI::dbExecute(con, "DELETE FROM search_candidates")
      DBI::dbExecute(con, "DELETE FROM search_attempts")
      DBI::dbExecute(con, "DELETE FROM search_queries")
    }
    DBI::dbExecute(con, "
      INSERT INTO search_queries (query_id, company_id, query_text, settings)
      SELECT query_id, company_id, query_text, ? FROM active_queries
      ON CONFLICT DO NOTHING", params = list(settings_json))

    if (first_run && !params$overwrite && !is.null(file) && file.exists(file)) {
      import_search_csv(con, file, ids, params)
    }
    pending <- DBI::dbGetQuery(con, "
      SELECT a.row_no, a.query_id FROM active_queries a
      JOIN search_queries q USING (query_id)
      WHERE q.status IN ('pending', 'failed')
      ORDER BY a.row_no")
    creds <- if (nrow(pending)) getBraveCreds(credentials)
    list(pending = pending, creds = creds)
  })
}

record_search_attempt <- function(con, query_id, http_status, error_code, page_offset) {
  DBI::dbExecute(con, "
    INSERT INTO search_attempts (query_id, http_status, error_code, page_offset)
    VALUES (?, ?, ?, ?)", params = list(query_id, http_status, error_code, page_offset))
}

save_search_result <- function(con, query_id, urls, raw_count) {
  status <- if (nrow(urls) > 0L) {
    "success"
  } else if (raw_count > 0L) {
    "all_filtered"
  } else {
    "no_hits"
  }

  # An interruption must leave either the complete result or a retryable query.
  DBI::dbWithTransaction(con, {
    if (nrow(urls) > 0L) {
      urls[["query_id"]] <- query_id
      DBI::dbAppendTable(con, "search_candidates", urls)
    }
    DBI::dbExecute(con, "
      UPDATE search_queries SET status = ?, raw_count = ?, candidate_count = ?,
        updated_at = CURRENT_TIMESTAMP WHERE query_id = ?",
      params = list(status, raw_count, nrow(urls), query_id))
  })
}

export_search_results <- function(con, ids, params, file, after_row = 0L, through_row = length(ids)) {
  fields <- c(params$scrape_attributes, "position")
  projection <- paste(DBI::dbQuoteIdentifier(con, fields), collapse = ", ")
  sql <- paste0("SELECT a.row_no, ", projection, "
    FROM active_queries a JOIN search_candidates c USING (query_id)
    WHERE a.row_no > ? AND a.row_no <= ?
    ORDER BY a.row_no, c.position")
  rows <- data.table::as.data.table(DBI::dbGetQuery(
    con, sql, params = list(after_row, through_row)
  ))
  indices <- rows[["row_no"]]
  rows[["row_no"]] <- NULL
  rows[[params$id_col]] <- ids[indices]
  if (after_row > 0L) {
    # Only intermediate snapshots append. Completion or restart rebuilds the
    # complete ordered export from committed rows, even after a partial write.
    data.table::fwrite(rows, file, append = TRUE)
  } else if (!is.null(file)) {
    extension <- if (endsWith(file, ".gz")) ".gz" else ""
    staged <- tempfile(".search-", tmpdir = dirname(file), fileext = extension)
    on.exit(unlink(staged), add = TRUE)
    data.table::fwrite(rows, staged)
    fs::file_move(staged, file)
  }
  rows
}

# Pre-DuckDB CSVs have no query identity. Bind only confirmed results to the
# supplied input on first import. Ambiguous historical ID-only rows stay pending.
import_search_csv <- function(con, file, ids, params) {
  if (file.size(file) == 0) {
    return(invisible(NULL))
  }
  id_col <- params$id_col
  candidates <- data.table::fread(file, colClasses = "character")
  if (!id_col %in% names(candidates)) {
    rlang::abort(glue::glue("Saved search results do not contain `{id_col}`."))
  }
  saved_ids <- candidates[[id_col]]
  if (is.numeric(ids) && !is.object(ids)) {
    # fwrite can serialize numeric IDs in scientific notation.
    scientific <- grepl("^[+-]?[0-9]+([.][0-9]+)?[eE][+-]?[0-9]+$", saved_ids)
    saved_ids[scientific] <- search_id_text(as.numeric(saved_ids[scientific]))
  }
  empty_file <- paste0(file, ".no-results.rds")
  empty_ids <- if (file.exists(empty_file)) search_id_text(readRDS(empty_file)) else character()
  legacy_ids <- c(saved_ids, empty_ids)
  if (any(!legacy_ids %in% search_id_text(ids))) {
    rlang::abort("Include all saved IDs in the first search to migrate this legacy CSV.")
  }
  # Older CSVs were always generated with these fixed request settings.
  if (params$country != "AT" || params$search_lang != "de" || params$ui_lang != "de-AT" ||
      !params$spellcheck || params$max_pages != 1L) {
    return(invisible(NULL))
  }

  empty_ids <- setdiff(empty_ids, saved_ids)
  if (length(empty_ids)) {
    DBI::dbWriteTable(con, "legacy_empty", data.frame(company_id = empty_ids), temporary = TRUE)
    DBI::dbExecute(con, "
      UPDATE search_queries SET status = 'no_hits', candidate_count = 0, source = 'legacy'
      WHERE company_id IN (SELECT company_id FROM legacy_empty)")
  }
  if (!nrow(candidates) || !all(params$scrape_attributes %in% names(candidates))) {
    return(invisible(NULL))
  }
  has_links <- "link" %in% names(candidates) && id_col != "link"
  if ("position" %in% names(candidates)) {
    ranks <- suppressWarnings(as.numeric(candidates[["position"]]))
  } else {
    if (!has_links) {
      return(invisible(NULL))
    }
    ranks <- stats::ave(seq_len(nrow(candidates)), saved_ids, FUN = seq_along)
  }
  candidates[["position"]] <- ranks
  valid <- is.finite(ranks) & ranks == trunc(ranks) & ranks > 0 & ranks <= params$count
  blocked_domains <- normalize_brave_blacklist(params$blacklisted_urls)
  if (has_links) {
    links <- candidates[["link"]]
    valid <- valid & !is.na(links) & nzchar(trimws(links))
    if (length(blocked_domains)) {
      valid <- valid & !brave_blocked_domains(brave_result_domains(links), blocked_domains)
    }
  } else if (length(blocked_domains)) {
    return(invisible(NULL))
  }
  # A conflicting rank or excluded candidate calls the whole result into question.
  invalid_ids <- saved_ids[!valid | duplicated(data.frame(saved_ids, ranks))]
  valid <- !saved_ids %in% invalid_ids
  if (!any(valid)) {
    return(invisible(NULL))
  }

  fields <- c(params$scrape_attributes, "position")
  saved <- candidates[valid, fields, with = FALSE]
  saved[["company_id"]] <- saved_ids[valid]
  DBI::dbWriteTable(con, "legacy_hits", saved, temporary = TRUE)
  projection <- paste(DBI::dbQuoteIdentifier(con, fields), collapse = ", ")
  DBI::dbExecute(con, paste0("
    INSERT INTO search_candidates (query_id, ", projection, ")
    SELECT a.query_id, ", projection, "
    FROM legacy_hits h JOIN active_queries a USING (company_id)"))
  DBI::dbExecute(con, "
    UPDATE search_queries AS q SET status = 'success', source = 'legacy',
      candidate_count = hits.n
    FROM (SELECT query_id, count(*) AS n FROM search_candidates GROUP BY query_id) hits
    WHERE q.query_id = hits.query_id")
}
