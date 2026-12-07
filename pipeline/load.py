"""Load: replace the raw tables with this run's snapshot of the sheet."""

TRACKER_FIELDS = ["sheet_row", "year_label", "number", "title", "author",
                  "start_date", "end_date", "days_taken", "genre", "rating"]
TBR_FIELDS = ["sheet_row", "is_read", "title", "author", "genre"]
GOODREADS_FIELDS = ["sheet_row", "book_id", "title", "author", "my_rating",
                    "number_of_pages", "original_publication_year", "date_read",
                    "date_added", "exclusive_shelf", "my_review", "isbn13"]


def _insert(cur, table: str, fields: list[str], rows: list[dict], run_id: int) -> None:
    cols = ", ".join(fields + ["run_id"])
    marks = ", ".join(["%s"] * (len(fields) + 1))
    cur.executemany(
        f"insert into {table} ({cols}) values ({marks})",
        [[r[f] for f in fields] + [run_id] for r in rows],
    )


def load_raw(conn, run_id: int, tracker: list[dict], tbr: list[dict],
             goodreads: list[dict]) -> None:
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("truncate raw.tracker_rows, raw.tbr_rows, raw.goodreads_rows")
        _insert(cur, "raw.tracker_rows", TRACKER_FIELDS, tracker, run_id)
        _insert(cur, "raw.tbr_rows", TBR_FIELDS, tbr, run_id)
        if goodreads:
            _insert(cur, "raw.goodreads_rows", GOODREADS_FIELDS, goodreads, run_id)


def titled(rows: list[dict]) -> int:
    return sum(1 for r in rows if r["title"].strip())
