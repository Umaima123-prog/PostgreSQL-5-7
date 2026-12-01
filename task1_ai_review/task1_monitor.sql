-- Monitor: run from a third session while A is sleeping and B has been started.
-- Shows what session B is waiting on.
\pset pager off

\echo --- what sessions A and B are doing right now
SELECT a.application_name AS session, a.pid, a.state, a.wait_event_type, a.wait_event,
       pg_blocking_pids(a.pid) AS blocked_by,
       left(regexp_replace(a.query, '\s+', ' ', 'g'), 60) AS current_query
FROM pg_stat_activity a
WHERE a.application_name IN ('task1_A', 'task1_B')
ORDER BY a.application_name;

\echo --- locks that are requested but not granted
SELECT a.application_name AS session, l.locktype, l.mode, l.granted, l.transactionid
FROM pg_locks l
JOIN pg_stat_activity a ON a.pid = l.pid
WHERE a.application_name IN ('task1_A', 'task1_B') AND NOT l.granted;
