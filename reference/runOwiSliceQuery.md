# Run an OWI query slice

Wraps the `owi query slice` command. Defaults reproduce the Austrian
legal pages query, while exposing the route, URL suffix, filter,
selected columns, collection, and CLI flags as parameters.

## Usage

``` r
runOwiSliceQuery(
  route = "all:latest/collectionName=legal",
  url_suffix = "at",
  where = NULL,
  select = c("id", "url", "url_domain", "url_subdomain", "url_suffix", "title",
    "main_content", "microdata", "address", "language", "warc_date"),
  collection = "austrian_legal_pages",
  no_ciff = TRUE,
  yes = TRUE,
  command = "owi",
  path_prepend = Sys.getenv("owilix_path"),
  local_base_path = file.path(path.expand("~"), ".owi", "public"),
  stdout = "",
  stderr = "",
  dry_run = FALSE
)
```

## Arguments

- route:

  Character scalar passed to `owi query slice -R`.

- url_suffix:

  Character scalar used in the default `where` clause.

- where:

  Optional character scalar passed to `owi query slice --where`. If
  `NULL`, a default filter is built from `url_suffix`.

- select:

  Character vector or scalar passed to `owi query slice --select`.
  Vectors are collapsed into a comma-separated selection.

- collection:

  Character scalar passed to `owi query slice --collection`.

- no_ciff:

  Logical scalar. If `TRUE`, add `--no-ciff`.

- yes:

  Logical scalar. If `TRUE`, add `--yes`.

- command:

  Character scalar with the OWI executable name or path.

- path_prepend:

  Optional character scalar with a directory to prepend to `PATH` for
  the system call. Defaults to `Sys.getenv("owilix_path")`.

- local_base_path:

  Character scalar with the local OWI access directory used to discover
  the created parquet files.

- stdout, stderr:

  Passed through to
  [`base::system2()`](https://rdrr.io/r/base/system2.html).

- dry_run:

  Logical scalar. If `TRUE`, return the command and arguments without
  executing the system call.

## Value

A list with command metadata and `parquet_path`. For executed commands,
`result` contains the return value from
[`base::system2()`](https://rdrr.io/r/base/system2.html).

## Examples

``` r
runOwiSliceQuery(dry_run = TRUE)
#> $command
#> [1] "owi"
#> 
#> $args
#>  [1] "query"                                                                                                                 
#>  [2] "slice"                                                                                                                 
#>  [3] "-R"                                                                                                                    
#>  [4] "all:latest/collectionName=legal"                                                                                       
#>  [5] "--where"                                                                                                               
#>  [6] "url_suffix='at' AND valid=true AND (ows_index=true OR ows_index IS NULL)"                                              
#>  [7] "--select"                                                                                                              
#>  [8] "id,\nurl,\nurl_domain,\nurl_subdomain,\nurl_suffix,\ntitle,\nmain_content,\nmicrodata,\naddress,\nlanguage,\nwarc_date"
#>  [9] "--collection"                                                                                                          
#> [10] "austrian_legal_pages"                                                                                                  
#> [11] "--no-ciff"                                                                                                             
#> [12] "--yes"                                                                                                                 
#> 
#> $env
#> character(0)
#> 
#> $parquet_path
#> [1] NA
#> 
if (FALSE) { # \dontrun{
runOwiSliceQuery(dry_run = FALSE)
# longer running examples
pq_slice <- runOwiSliceQuery(dry_run = FALSE,route = "all:2026-01-01..2026-08-13/collectionName=legal")
} # }

```
