# reading-pipeline

A small scheduled data pipeline. Once a day it pulls my reading log from a
Google Sheet, combines it with my Goodreads library export and Open Library,
loads everything into Postgres (Neon), runs data quality checks, and rebuilds
a few metric views.

The sheet is hand-entered, so it has the usual problems: trailing spaces,
genres spelled several ways, dates missing for older books, a Year column
filled in on only one row per block. The pipeline keeps the sheet exactly as
exported in a raw layer and builds a clean layer on top, so any number can be
traced back to the sheet row it came from.

## How it works

```mermaid
flowchart LR
  sheet[Google Sheet<br/>Tracker + TBR tabs] -->|CSV export| extract
  gr[Goodreads export<br/>in its own tab] -->|CSV export| extract
  ol[Open Library API] -->|new books only| enrich
  extract --> raw[(raw.*<br/>text, as exported)]
  enrich --> raw
  raw -->|transform.sql| clean[(clean.books)]
  clean --> checks{checks}
  checks -->|pass| metrics[(metrics.* views)]
  checks -->|error| rollback[roll back,<br/>keep last good version]
  checks --> ops[(ops.pipeline_runs<br/>ops.check_results)]
```

| Step | Code | What it does |
| --- | --- | --- |
| Extract | `pipeline/extract.py` | Fetches the Tracker, TBR and Goodreads tabs as CSV. Stops the run if an expected column is missing or renamed. |
| Load | `pipeline/load.py` | Replaces `raw.tracker_rows`, `raw.tbr_rows` and `raw.goodreads_rows` with this run's snapshot. Every cell is stored as text, with its sheet row number. |
| Enrich | `pipeline/enrich.py` | Looks up books it has not seen before on Open Library and stores the response in `raw.openlibrary_lookups`. Each book is fetched once. |
| Transform | `sql/transform.sql` | Builds `clean.books`: tidies text, parses dates and ratings, splits genres, fills the Year label down, works out each book's status, drops TBR titles already in the Tracker tab, and matches each book to its Goodreads row. |
| Check | `sql/checks/*.sql` | Each file is a query that returns the rows that are wrong. |
| Metrics | `sql/metrics.sql` | Views that define each metric once. |

Goodreads has no public API or feed, so its data arrives as the library
export, imported by hand into a tab of the same sheet. Books are matched
between the two sources on a normalised title (case, punctuation, leading
article, plural "s", spacing and the series suffix Goodreads adds are
ignored); a match on only part of a title also needs the same author surname.

Transform and checks run in one transaction. If an error-level check fails,
the transaction is rolled back, `clean.books` stays at its last good version,
and the run exits non-zero so the scheduled job shows as failed. The raw
tables and the run log are committed either way, so the bad rows can be
inspected.

## Checks

| Check | Level | Fails when |
| --- | --- | --- |
| `unparseable_dates` | error | a date cell is not a M/D/YYYY date |
| `rating_invalid` | error | a rating is not a number from 0 to 5 |
| `finish_before_start` | error | a book's end date is before its start date |
| `date_in_future` | error | a start or end date is later than today |
| `duplicate_books` | error | the same title and author is on two Tracker rows |
| `row_count_drop` | error | a tab has over 10% fewer rows than the last successful run |
| `missing_author_or_genre` | warn | a book has no author or no genre |
| `days_taken_mismatch` | warn | the sheet's Days Taken differs from end minus start |
| `year_label_mismatch` | warn | a book's finish year is not in the sheet's Year label |
| `tbr_read_not_in_tracker` | warn | a TBR book is ticked as read but has no Tracker row |
| `page_count_out_of_range` | warn | a page count is under 20 or over 2000 |
| `finished_without_page_count` | warn | a finished book has no page count from either source |
| `goodreads_rating_mismatch` | warn | the sheet and Goodreads ratings differ by a star or more |
| `goodreads_read_not_in_sheet` | warn | a book on the Goodreads read shelf has no row in the sheet |
| `author_spelling_mismatch` | warn | the author's surname differs between the sheet and Goodreads |
| `goodreads_export_stale` | warn | nothing has been added to the Goodreads export for over 30 days |

Warnings are logged and the run continues. To add a check, add a `.sql` file
whose first line is `-- severity: error` or `-- severity: warn`.

### What the checks found in the real sheet

- **Year label.** The sheet's Year column has labels for 2021-2023, 2024 and
  2025 but none for 2026, so 86 books finished in 2026 sat under "2025"
  (sheet rows 141-227). Anything grouped by that column would report 2025 as
  184 books instead of 98. The label has since been added to the sheet and the
  check passes; the metric views group by the finish date either way.
- **Page count coverage.** With Open Library alone, 54 of 222 finished books
  had no page count, so "pages read" was short by roughly a quarter. Adding
  the Goodreads export as a second source brought that down to 7.
- **Ratings that disagree.** 26 books are rated at least a full star apart in
  the sheet and on Goodreads. The two are not the same scale: the sheet has
  always taken decimals, while Goodreads only allowed whole stars until it
  recently added quarter and half stars, so older Goodreads ratings are
  coarser. The sheet is treated as the source of truth, and every metric
  uses the sheet rating; the Goodreads rating is kept only for this check.
- **Author spellings.** 15 books have the author's surname spelled differently
  in the sheet than on Goodreads, nearly all the same author.
- **Books in one place only.** 18 books on the Goodreads read shelf have no
  row in the sheet, mostly ones read before the sheet existed.

## Metric definitions

Defined in `sql/metrics.sql`.

- **Finished**: a Tracker row with a rating, unless it has a start date and no
  end date (that is still being read).
- **`metrics.books_per_month`, `metrics.yearly_summary`**: finished books
  grouped by finish date. Finished books with no dates (most of 2021-2023) are
  left out of these two views.
- **Pages read**: the sum of page counts, taken from the Goodreads edition
  when the book is matched there and from Open Library's median across
  editions otherwise (`page_count_source` records which). Books with neither
  add 0 and are counted in `books_without_pages`.
- **`metrics.genre_mix`**: finished books per genre tag. A book with two tags
  counts under both, so the percentages add up to more than 100.

## Run log

```sql
select run_id, started_at, status, tracker_rows, tbr_rows, clean_books,
       checks_failed, checks_warned, error
from ops.pipeline_runs order by run_id desc limit 10;

select check_name, severity, failing_rows, sample
from ops.check_results
where run_id = (select max(run_id) from ops.pipeline_runs) and failing_rows > 0;
```

## Setup

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env    # then fill in DATABASE_URL, SHEET_ID and the tab gids
pytest -q
python -m pipeline.run
```

The sheet needs link sharing set to "anyone with the link can view". The first
run looks up every book on Open Library and takes a few minutes; later runs
only look up new books.

The schedule is in `.github/workflows/pipeline.yml` (daily, and on demand from
the Actions tab). It needs two repository secrets, `DATABASE_URL` and
`SHEET_ID`, and three repository variables, `TRACKER_GID`, `TBR_GID` and
`GOODREADS_GID`. The Goodreads tab is optional; without it the pipeline runs
on the sheet and Open Library alone.

## Sheet script

`sheet/add_want_to_read_to_tbr.gs` is a Google Apps Script that lives in the
sheet, not in the pipeline. It adds a menu item that copies books from the
Goodreads want-to-read shelf into the TBR tab when they are not already in
the sheet, using the same title matching rule as the pipeline.

## Not done yet

- Refreshing Goodreads is a manual export and import. The
  `goodreads_export_stale` check is the reminder.
- The raw tables hold only the latest snapshot, so there is no history of how
  a row changed between runs.
- Orchestration is a single script on a cron schedule. The steps are separate
  functions and would map onto tasks in an Airflow DAG.
