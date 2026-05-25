# Incident Note — Accidental UPDATE Without WHERE Clause

**Database:** CodeJudge (`codejudge_raw.db`)
**Severity:** Critical
**Status:** Hypothetical — documented for prevention

---

## What Went Wrong

A developer meant to fix the score for one submission where a scoring bug caused an overflow. The intended query was:

```sql
UPDATE submissions SET score = 100 WHERE submission_id = 453;
```

Instead, they accidentally ran:

```sql
UPDATE submissions SET score = 100;
```

The `WHERE` clause was left out. SQLite ran the UPDATE against every row in the table without any error or warning.

---

## What Data Was Affected

The `submissions` table has **2,501 rows**. Every single row had its `score` overwritten to `100`, regardless of:

- What the original score was (0, 30, 75, etc.)
- The submission status (Wrong Answer, TLE, CE — all now show score=100)
- The problem's `max_score` (problems with `max_score=50` now have submissions scored at 100 — double the maximum)

Other tables affected downstream:

- **`enrollments.final_grade`** — if grades are derived from submission scores, every student's grade is now based on bad data.
- **`test_results.awarded_points`** — the sum of awarded_points per submission no longer matches `submissions.score` for any row.
- **Leaderboards and analytics** — any report on average score, top performers, problem difficulty, or contest results is completely wrong.

**2,501 score values were silently overwritten.** There's no indication in the table itself of which values changed or what they were before.

---

## How the Issue Could Be Detected

1. **Row count check:** `SELECT COUNT(*) FROM submissions WHERE score = 100` returns 2501 — all rows. Suspicious if the typical accept rate is around 30%.

2. **Domain check:** Joining `submissions` to `problems` and checking `score > max_score` would return a large number — many submissions now exceed the problem's limit.

3. **Status-score mismatch:** `SELECT COUNT(*) FROM submissions WHERE status != 'Accepted' AND CAST(score AS REAL) = 100` returns thousands of rows — failed submissions showing perfect scores is logically impossible.

4. **Audit log:** If `operation_requests` was being used as a changelog, no approved request for a bulk score update would exist — the change happened outside the normal workflow.

5. **Backup comparison:** Diffing the current database against yesterday's backup would immediately show that every `score` column in `submissions` changed.

---

## How Rollback, Backups, or Transactions Could Have Helped

**Transactions (most important):**
If the developer had wrapped the UPDATE in a transaction:

```sql
BEGIN;
UPDATE submissions SET score = 100;
-- developer checks row count
SELECT COUNT(*) FROM submissions WHERE score = 100;  -- returns 2501
ROLLBACK;  -- undo everything before it's committed
```

The transaction was never committed. ROLLBACK restores all 2,501 rows to their original values instantly. A quick sanity check between `BEGIN` and `COMMIT` would have caught the mistake before any damage became permanent.

**Backups:**
A daily backup of `codejudge_raw.db` allows a point-in-time restore. The downside is losing any legitimate changes made since the last backup — but it's the fallback when no transaction was used.

**Write-ahead log (WAL):**
SQLite's WAL mode keeps a journal of recent transactions. If the accidental UPDATE was the only write in the session and the session is still open, the WAL might allow recovery without a full restore.

---

## Preventive Measures

1. **Always wrap DML in a transaction.** Every UPDATE, DELETE, or INSERT on production data should be inside `BEGIN ... COMMIT`. This gives a review window before changes are permanent.

2. **Test the WHERE clause with a SELECT first.** Before running `UPDATE submissions SET score = 100 WHERE submission_id = 453`, run `SELECT * FROM submissions WHERE submission_id = 453` and check that exactly one row comes back.

3. **Use `SELECT changes()` inside the transaction.** After the UPDATE but before COMMIT, `changes()` in SQLite returns how many rows were modified. If it returns 2501 instead of 1, ROLLBACK immediately.

4. **Enable safe-update mode where possible.** Some DB clients (e.g. MySQL Workbench) have a setting that refuses UPDATE/DELETE without a WHERE clause. Worth enabling on developer machines.

5. **Apply least privilege.** Developer accounts used for debugging should be read-only on production. Bulk changes should go through the approved workflow (`operation_requests`) with a second reviewer.

6. **Maintain automated daily backups.** At most 24 hours of data should ever be at risk. Backups should also be tested by restoring to a test instance periodically.

7. **Log all DML on production.** An audit log or a trigger on `submissions` that records old values before any UPDATE is the last line of defence when transactions and backups both fail.
