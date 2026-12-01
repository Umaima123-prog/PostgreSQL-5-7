 Exercise 5 – Query Performance Analysis

1. Dataset Generation

I generated 50,000 repeatable reservation records with a realistic distribution of statuses, including shipped, cancelled, and pending reservations. The records covered a period of 180 days. Each reservation contained between one and three reservation lines.

I refreshed PostgreSQL statistics using `VACUUM (ANALYZE)`.

2. Before Adding the Index

I selected Report 3 (Daily Shipped Units) and captured its execution plan using `EXPLAIN (ANALYZE, BUFFERS)`.

PostgreSQL used a Sequential Scan on the reservations table. It examined the records and returned 1,382 matching reservations while removing 48,618 rows through filtering.

The execution time was **23.853 ms**.

3. Index Creation

I created a partial index on the `shipped_at` column:

```sql
CREATE INDEX reservations_shipped_at_idx
ON reservations (shipped_at)
WHERE status = 'shipped';
```

This index was justified because the report filters shipped reservations within a specific date range. A partial index also avoids storing entries for cancelled and pending reservations.

**4. After Adding the Index**

After refreshing statistics, I executed the same report with the same date parameters.

PostgreSQL selected an Index Scan using `reservations_shipped_at_idx` instead of a Sequential Scan on the reservations table.

The query returned the same 1,382 matching reservations. Its execution time decreased to **17.860 ms**.
5. Performance Comparison**

| Metric | Before | After |
|---|---:|---:|
| Reservation scan | Sequential Scan | Index Scan |
| Matching rows | 1,382 | 1,382 |
| Execution time | 23.853 ms | 17.860 ms |
| Shared buffer hits | 1,231 | 1,809 |
| Shared buffer reads | 0 | 6 |

The execution time improved by approximately **25.1%**.

The buffer counts increased after indexing, so the improvement should not be interpreted as a reduction in every resource metric. The execution plans also show a change in join strategies from Nested Loops to Hash Joins.

6. Conclusion

The partial index improved the execution time of Report 3. PostgreSQL automatically selected the index because it was suitable for the date-range and status filters.

This experiment demonstrates how an appropriate index can improve query performance without forcing the database to use it.