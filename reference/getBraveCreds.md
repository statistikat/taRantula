# Retrieve Brave Search Credentials

Reads Brave Search API credentials from the `SCRAPING_APIKEY_BRAVE`
environment variable.

## Usage

``` r
getBraveCreds(credentials = list())
```

## Arguments

- credentials:

  Optional named list with an API key to use in place of the environment
  variable. Use `key` or `SCRAPING_APIKEY_BRAVE` as the name.

## Value

A named list with element `key`.
