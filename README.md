# reading-pipeline

A small scheduled data pipeline. Once a day it pulls my reading log from a
Google Sheet, adds page counts from Open Library, loads everything into
Postgres (Neon), runs data quality checks, and rebuilds a few metric views.

The sheet is hand-entered, so it has the usual problems: trailing spaces,
genres spelled several ways, dates missing for older books, a Year column
filled in on only one row per block. The pipeline keeps the sheet exactly as
exported in a raw layer and builds a clean layer on top, so any number can be
traced back to the sheet row it came from.

## How it works

```mermaid
flowchart LR
  sheet[Google Sheet<br/>Tracker + TBR tabs] -->|CSV export| extract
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
| Extract | `pipeline/extract.py` | Fetches both tabs as CSV. Stops the run if an expected column is missing or renamed. |
| Load | `pipeline/load.py` | Replaces `raw.tracker_rows` and `raw.tbr_rows` with this run's snapshot. Every cell is stored as text, with its sheet row number. |
| Enrich | `pipeline/enrich.py` | Looks up books it has not seen before on Open Library and stores the response in `raw.openlibrary_lookups`. Each book is fetched once. |
| Transform | `sql/transform.sql` | Builds `clean.books`: tidies text, parses dates and ratings, splits genres, fills the Year label down, works out each book's status, and drops TBR titles already in the Tracker tab. |
| Check | `sql/checks/*.sql` | Each file is a query that returns the rows that are wrong. |
| Metrics | `sql/metrics.sql` | Views that define each metric once. |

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
| `page_count_out_of_range` | warn | Open Library's page count is under 20 or over 2000 |
| `no_openlibrary_match` | warn | a finished book has no Open Library match |

Warnings are logged and the run continues. To add a check, add a `.sql` file
whose first line is `-- severity: error` or `-- severity: warn`.

### What the checks found in the real sheet

- **Year label.** The sheet's Year column has labels for 2021-2023, 2024 and
  2025 but none for 2026, so 86 books finished in 2026 sat under "2025"
  (sheet rows 141-227). Anything grouped by that column would report 2025 as
  184 books instead of 98. The label has since been added to the sheet and the
  check passes; the metric views group by the finish date either way.
- **Page count coverage.** 54 of 222 finished books have no page count from
  Open Library, so "pages read" is an undercount by roughly a quarter. Some of
  these are misspelled author names in the sheet; most are newer titles Open
  Library has no page count for. `books_without_pages` in the monthly view
  shows how many books each month's total is missing.

## Metric definitions

Defined in `sql/metrics.sql`.

- **Finished**: a Tracker row with a rating, unless it has a start date and no
  end date (that is still being read).
- **`metrics.books_per_month`, `metrics.yearly_summary`**: finished books
  grouped by finish date. Finished books with no dates (most of 2021-2023) are
  left out of these two views.
- **Pages read**: the sum of Open Library's median page count across editions.
  Books with no match add 0 and are counted in `books_without_pages`.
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
cp .env.example .env    # then fill in DATABASE_URL, SHEET_ID, TBR_GID
pytest -q
python -m pipeline.run
```

The sheet needs link sharing set to "anyone with the link can view". The first
run looks up every book on Open Library and takes a few minutes; later runs
only look up new books.

The schedule is in `.github/workflows/pipeline.yml` (daily, and on demand from
the Actions tab). It needs two repository secrets, `DATABASE_URL` and
`SHEET_ID`, and two repository variables, `TRACKER_GID` and `TBR_GID`.

## Not done yet

- The raw tables hold only the latest snapshot, so there is no history of how
  a row changed between runs.
- Orchestration is a single script on a cron schedule. The steps are separate
  functions and would map onto tasks in an Airflow DAG.
