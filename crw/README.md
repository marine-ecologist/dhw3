# CoralTemp v3.1 reef DHW

Everything runs from this folder. One workflow, `.github/workflows/coraltemp.yml`, runs it daily at 21:37 UTC. GitHub only reads workflows from that location.

| File | What it is |
| --- | --- |
| `update.R` | Adds new days to the current year (from 1 January 2026) and updates the annual maxima |
| `history.R` | Adds past months of DHW, 25 March 1985 to 31 December 2025 |
| `stats.R` | For each past month, adds SST, SST anomaly, MMM, HotSpot and alert area next to the DHW |
| `test.R` | Checks the scripts on synthetic data |
| `weights.csv` | Area (m²) of each reef in each 0.05° cell |
| `mmm.csv` | NOAA's maximum monthly mean SST (climatology v3.1) for each cell |
| `daily/` | Output: DHW, one file per month, plus `history.csv`, the index of past months |
| `stats/` | Output: all statistics, one compressed file per past month |
| `state.rds` | Output: checkpoint, so each run resumes where the last one stopped |

The annual table stays at `data/CRW_DHWmax.csv`, because the website reads it there. Its last observation date is in `data/CRW_DHWmax.csv.date`.

## Running it

In GitHub Actions, run **CoralTemp reef DHW**. Each run tests the scripts, updates the current year, then adds up to 12 past months of DHW and up to 12 of the full statistics (choose 0 to 490 when starting it by hand). Each month is its own commit, so an interrupted run resumes. Once all 490 months are done, those steps find nothing to do.

On your own computer, with R, ncdf4 and curl:

    cd crw
    Rscript test.R
    Rscript update.R
    Rscript history.R 1
    Rscript stats.R 1

The DHW history is 14,892 NOAA downloads and about 220 MB of files. The full statistics need another 44,676 downloads (about 300 GB, deleted as they are read) and add about 300 MB of files.

## Daily statistics

Each `stats/CRW_YYYY-MM.csv.xz` has one row per reef and UTC day, sorted by reef. `read_csv()` and `read.csv()` open it directly. Days run from 25 March 1985, NOAA's first DHW day, to 31 December 2025.

| Column | Meaning |
| --- | --- |
| `sst` | Sea surface temperature, °C |
| `ssta` | SST anomaly, °C |
| `mmm` | Maximum monthly mean SST, °C. Fixed for each reef |
| `hotspot` | SST minus MMM, °C. Negative when cooler than the MMM |
| `dhw` | Degree heating weeks, °C-weeks, copied from `daily/` |
| `alert_area` | Bleaching Alert Area level covering most of the reef (a tie takes the higher) |
| `alert_max` | Highest alert level in any cell on the reef |
| `valid_area_fraction` | Share of the reef area with data |

SST, anomaly, MMM and HotSpot are averaged over the reef by area, to two decimals. Alert levels are categories, so they are not averaged: 0 no stress, 1 watch, 2 warning, 3 to 7 alert levels 1 to 5 (NOAA's current scale, `baa5`).

## Definitions

- **Daily:** NOAA DHW averaged over each reef by area, in °C-weeks to three decimals. `valid_area_fraction` is the share of the reef area with data. A reef with no data has `NA` DHW and zero coverage.
- **Annual:** the calendar-year maximum of each cell, averaged over each reef, to one decimal. Where cells peak on different days this is higher than the largest daily mean.
- **IDs are text.** One unnamed reef has the literal ID `NA`.
- Values for 1985 to 2025 in the annual table are never changed. The current year is provisional.
- A day NOAA has not posted yet is retried on the next run. After three days a missing file fails the run, as does a day when 95% or fewer of reefs have data.
- Days already added are assumed unchanged. To pick up NOAA revisions, or to change the weights, remove `state.rds`, `daily/`, `stats/` and the 2026 onward columns of the annual table, then run again.

## Weights

Calculated from the `gbr_reefs` polygons saved in the dhw3 project workspace (`.RData`), intersected with the NOAA grid in EPSG 3577. They cover all 4,039 reefs in the annual table. Against NOAA's own annual maximum grids they reproduce the existing table to within rounding (0.06) for 97 to 99% of reefs in 1998, 2016, 2020, 2024 and 2025. The same reef boundaries are used for every year.

## Reading it in R

    library(tidyverse)
    moore <- list.files("crw/stats", "^CRW_", full.names = TRUE) |>
      map(\(f) read_csv(f, na = "", col_types = cols(date = "D", .default = "c")) |>
            filter(ID == "16-071")) |>
      list_rbind() |>
      mutate(across(-c(date, ID), \(x) parse_double(x, na = "NA")))

NOAA source: https://www.star.nesdis.noaa.gov/pub/sod/mecb/crw/data/5km/v3.1_op/nc/v1.0/daily/
