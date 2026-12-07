"""Enrich: look up each new book on Open Library, once, and keep the answer."""
import os
import time

import requests
from psycopg.types.json import Jsonb

SEARCH_URL = "https://openlibrary.org/search.json"
FIELDS = "key,title,author_name,first_publish_year,number_of_pages_median"
HEADERS = {"User-Agent": "reading-pipeline/1.0 (scheduled personal data pipeline)"}

NEW_BOOKS = """
select distinct on (book_key) book_key, title, author
from (
  select clean.book_key(title, author) as book_key,
         clean.tidy(title) as title, clean.tidy(author) as author
  from raw.tracker_rows
  union all
  select clean.book_key(title, author), clean.tidy(title), clean.tidy(author)
  from raw.tbr_rows
) b
where title is not null
  and not exists (select 1 from raw.openlibrary_lookups ol where ol.book_key = b.book_key)
order by book_key
limit %s
"""


def lookup(title: str, author: str | None) -> dict | None:
    params = {"title": title, "limit": 1, "fields": FIELDS}
    if author:
        params["author"] = author
    resp = requests.get(SEARCH_URL, params=params, headers=HEADERS, timeout=30)
    resp.raise_for_status()
    docs = resp.json().get("docs", [])
    return docs[0] if docs else None


def enrich(conn) -> int:
    """Returns how many books were looked up. Network errors stop the step
    early without failing the run; the remaining books are tried next time."""
    limit = int(os.environ.get("OL_MAX_LOOKUPS", "500"))
    books = conn.execute(NEW_BOOKS, [limit]).fetchall()
    done = 0
    for book_key, title, author in books:
        try:
            doc = lookup(title, author)
        except requests.RequestException as exc:
            print(f"  open library unavailable, stopping enrichment early: {exc}")
            break
        conn.execute(
            "insert into raw.openlibrary_lookups (book_key, found, payload) values (%s, %s, %s)"
            " on conflict (book_key) do nothing",
            [book_key, doc is not None, Jsonb(doc) if doc else None],
        )
        conn.commit()
        done += 1
        time.sleep(0.4)  # stay well inside Open Library's rate limits
    return done
