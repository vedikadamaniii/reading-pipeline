-- severity: error
-- A tab has over 10% fewer titled rows than the last successful run.
select cur.run_id, prev.run_id as previous_run,
       prev.tracker_rows as tracker_before, cur.tracker_rows as tracker_now,
       prev.tbr_rows as tbr_before, cur.tbr_rows as tbr_now
from ops.pipeline_runs cur
join lateral (
  select * from ops.pipeline_runs
  where status = 'success' and run_id < cur.run_id
  order by run_id desc limit 1) prev on true
where cur.run_id = current_setting('pipeline.run_id')::bigint
  and (cur.tracker_rows < 0.9 * prev.tracker_rows or cur.tbr_rows < 0.9 * prev.tbr_rows)
