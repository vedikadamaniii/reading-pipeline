-- severity: warn
-- A finished book has no page count from Goodreads or Open Library.
select book_id, title, author
from clean.books
where status = 'finished' and page_count is null
