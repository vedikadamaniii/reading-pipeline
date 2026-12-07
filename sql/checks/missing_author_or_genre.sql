-- severity: warn
-- A book has no author or no genre.
select book_id, title, author, genres
from clean.books
where author is null or cardinality(genres) = 0
