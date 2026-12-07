-- severity: warn
-- Open Library's page count is under 20 or over 2000.
select book_id, title, author, page_count
from clean.books
where page_count is not null and page_count not between 20 and 2000
