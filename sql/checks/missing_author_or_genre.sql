-- severity: warn
-- A book has no author, or a Tracker book has no genre.
select book_id, title, author, genres
from clean.books
where author is null or (source = 'tracker' and cardinality(genres) = 0)
