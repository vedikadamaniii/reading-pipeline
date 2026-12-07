"""Extract: pull both sheet tabs as CSV and turn them into rows of raw text."""
import csv
import io
import os
from pathlib import Path

import requests

TRACKER_COLUMNS = {
    "Year": "year_label", "Number": "number", "Title": "title", "Author": "author",
    "Start Date": "start_date", "End Date": "end_date", "Days Taken": "days_taken",
    "Genre": "genre", "Rating (1-5)": "rating",
}
TBR_COLUMNS = {"Read": "is_read", "Book": "title", "Author": "author", "Genre": "genre"}
GOODREADS_COLUMNS = {
    "Book Id": "book_id", "Title": "title", "Author": "author", "My Rating": "my_rating",
    "Number of Pages": "number_of_pages",
    "Original Publication Year": "original_publication_year",
    "Date Read": "date_read", "Date Added": "date_added",
    "Exclusive Shelf": "exclusive_shelf", "My Review": "my_review", "ISBN13": "isbn13",
}


class SchemaDrift(Exception):
    """The sheet's columns are not the ones this pipeline expects."""


def fetch_tab(sheet_id: str, gid: str) -> str:
    url = f"https://docs.google.com/spreadsheets/d/{sheet_id}/export"
    resp = requests.get(url, params={"format": "csv", "gid": gid}, timeout=30)
    resp.raise_for_status()
    if "text/csv" not in resp.headers.get("content-type", ""):
        # Google answers with an HTML sign-in page when link sharing is off.
        raise RuntimeError(f"Tab gid={gid} did not come back as CSV; is link sharing on?")
    return resp.content.decode("utf-8")


def read_tab(env_path_var: str, sheet_id: str, gid: str) -> str:
    """Use a local CSV if its path is set (for tests), otherwise fetch."""
    local = os.environ.get(env_path_var)
    return Path(local).read_text(encoding="utf-8") if local else fetch_tab(sheet_id, gid)


def _rows(text: str, columns: dict, header_index: int) -> list[dict]:
    grid = list(csv.reader(io.StringIO(text)))
    header = [h.strip() for h in grid[header_index]]
    missing = [c for c in columns if c not in header]
    if missing:
        raise SchemaDrift(f"Missing column(s) {missing}; found {header}")
    position = {field: header.index(col) for col, field in columns.items()}
    out = []
    for i, row in enumerate(grid[header_index + 1:], start=header_index + 2):
        cell = lambda p: row[p] if p < len(row) else ""
        out.append({"sheet_row": i, **{f: cell(p) for f, p in position.items()}})
    return out


def parse_tracker(text: str) -> list[dict]:
    return _rows(text, TRACKER_COLUMNS, header_index=0)


def parse_goodreads(text: str) -> list[dict]:
    return _rows(text, GOODREADS_COLUMNS, header_index=0)


def parse_tbr(text: str) -> list[dict]:
    # The TBR tab has a title line and a blank line above its header.
    grid = list(csv.reader(io.StringIO(text)))
    for i, row in enumerate(grid[:10]):
        if row and row[0].strip() == "Read":
            return _rows(text, TBR_COLUMNS, header_index=i)
    raise SchemaDrift("Could not find the TBR header row (first cell 'Read').")
