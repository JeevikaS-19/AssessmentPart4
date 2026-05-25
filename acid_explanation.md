# ACID Explanation — Transaction Scenario 1

## Transaction Reference

**Scenario 1** from `transactions.sql`:
A student submits a solution. The transaction inserts a new row into `stg_submissions`, inserts three test result rows into `stg_test_results`, then updates the submission's `score` and `status` based on those results.

```sql
BEGIN;
    INSERT INTO stg_submissions (...) VALUES (9001, 5, 3, ...);
    INSERT INTO stg_test_results (...) VALUES (90001, 9001, 11, 'pass', ...);
    INSERT INTO stg_test_results (...) VALUES (90002, 9001, 12, 'pass', ...);
    INSERT INTO stg_test_results (...) VALUES (90003, 9001, 13, 'fail', ...);
    UPDATE stg_submissions SET score = 50, status = 'Wrong Answer' WHERE submission_id = 9001;
COMMIT;
```

---

## Atomicity

**Definition:** All operations in a transaction either succeed together or fail together.

**How it applies here:**
The transaction has five DML statements — one INSERT into `stg_submissions`, three INSERTs into `stg_test_results`, and one UPDATE on `stg_submissions`. Together they represent one logical action: recording a student's submission with its test results.

If the third INSERT into `stg_test_results` fails (say `test_case_id=13` doesn't exist and violates the FK), the whole transaction rolls back — including the submission INSERT that already succeeded. The database never ends up with a submission that has only two out of three test result rows. Either the full set is there, or nothing is.

---

## Consistency

**Definition:** A transaction moves the database from one valid state to another, respecting all constraints.

**How it applies here:**
Before the transaction runs, all constraints are satisfied. After COMMIT, the new state has to be equally valid:

- `submission_id=9001` in `stg_submissions` references `student_id=5` and `problem_id=3` — both exist, so the FK constraints hold.
- Each `stg_test_results` row references `submission_id=9001` (just inserted) and a valid `test_case_id` — FKs satisfied.
- `score=50` is between 0 and `max_score=100` for `problem_id=3` — domain rule satisfied.
- `status='Wrong Answer'` is in the allowed set — CHECK constraint satisfied.

If any constraint would be violated, the DBMS rejects the change and the database stays in its previous valid state.

---

## Isolation

**Definition:** Transactions running at the same time shouldn't interfere with each other. Intermediate states aren't visible outside the transaction.

**How it applies here:**
While this transaction is in progress, another session querying `stg_submissions` for `submission_id=9001` won't see the partially-inserted row. The submission only becomes visible to others after COMMIT.

This matters in practice: if a leaderboard query ran between the INSERT into `stg_submissions` and the UPDATE that sets the final score, it would see `score=0` with `status='Pending'` — wrong data. Isolation prevents that. Other sessions only ever see the old state (submission doesn't exist) or the final committed state (score=50, status='Wrong Answer').

SQLite uses serialized transaction isolation by default, which is the strongest form — transactions effectively run one at a time.

---

## Durability

**Definition:** Once committed, changes are permanent even if the system crashes right after.

**How it applies here:**
After `COMMIT` runs, all five operations are written to disk. If the server loses power a second later, the submission and its test results are still there when the database restarts.

SQLite achieves this through a write-ahead log (WAL) or journal file. The COMMIT is only confirmed after the data is safely flushed. If a crash happened mid-transaction (before COMMIT), SQLite automatically rolls it back on restart — durability for committed data, automatic rollback for uncommitted data.

In the context of CodeJudge: once a submission is confirmed (COMMIT), the student's score and test results are permanent — a server reboot can't erase them.

---

## Summary

| Property | Guarantee | What breaks if violated in Scenario 1 |
|---|---|---|
| Atomicity | All 5 ops succeed or none do | Submission exists but test results are missing → wrong score |
| Consistency | All constraints hold after commit | FK violation leaves orphan test results in an invalid state |
| Isolation | Intermediate state not visible to others | Leaderboard reads score=0 for an in-progress submission |
| Durability | Committed data survives crashes | Student's accepted submission disappears after a server reboot |
