-- transactions.sql
-- Task 3: Transaction scenarios
-- All transactions run on staging copies.
-- Requires: PRAGMA foreign_keys = ON

PRAGMA foreign_keys = ON;

-- Setup: staging tables for transaction work

DROP TABLE IF EXISTS stg_submissions;
CREATE TABLE stg_submissions AS SELECT * FROM submissions;

DROP TABLE IF EXISTS stg_test_results;
CREATE TABLE stg_test_results AS SELECT * FROM test_results;

DROP TABLE IF EXISTS stg_enrollments;
CREATE TABLE stg_enrollments AS SELECT * FROM enrollments;

DROP TABLE IF EXISTS stg_regrade_requests;
CREATE TABLE stg_regrade_requests AS SELECT * FROM regrade_requests;


-- SCENARIO 1: Student submits a solution
-- Inserts a new submission, then its per-test-case results, then updates the score.
-- All five operations must succeed together or none of them are saved.
-- Uses: COMMIT

SELECT '=== SCENARIO 1: BEFORE ===' AS step;
SELECT COUNT(*) AS submission_count FROM stg_submissions;
SELECT COUNT(*) AS result_count     FROM stg_test_results;

BEGIN;

    -- Insert the new submission (status starts as Pending, score=0)
    INSERT INTO stg_submissions
        (submission_id, student_id, problem_id, contest_id,
         language, submitted_at, status, score, runtime_ms)
    VALUES
        (9001, 5, 3, NULL,
         'Python', '2024-12-01 09:00:00', 'Pending', 0, NULL);

    -- Insert test case results (problem_id=3 has test_case_ids 11, 12, 13)
    INSERT INTO stg_test_results
        (result_id, submission_id, test_case_id,
         result_status, runtime_ms, memory_kb, awarded_points)
    VALUES
        (90001, 9001, 11, 'pass', 34, 2048, 25),
        (90002, 9001, 12, 'pass', 37, 2100, 25),
        (90003, 9001, 13, 'fail', 55, 2048, 0);

    -- Update score to the sum of awarded points, set final status
    UPDATE stg_submissions
    SET score  = (
            SELECT SUM(CAST(awarded_points AS INTEGER))
            FROM stg_test_results
            WHERE submission_id = 9001
        ),
        status = 'Wrong Answer'  -- not all test cases passed
    WHERE submission_id = 9001;

COMMIT;

SELECT '=== SCENARIO 1: AFTER (COMMITTED) ===' AS step;
SELECT submission_id, student_id, problem_id, status, score
FROM stg_submissions WHERE submission_id = 9001;
SELECT result_id, submission_id, test_case_id, result_status, awarded_points
FROM stg_test_results WHERE submission_id = 9001;

-- Expected result: submission_id=9001 with status='Wrong Answer' and score=50.
-- Three test_results rows for submission_id=9001.
-- If any INSERT had failed (e.g. FK violation), the whole transaction rolls back —
-- neither the submission nor the test results would exist.


-- SCENARIO 2: Duplicate enrollment attempt — rolled back
-- Student tries to enroll in a course they're already enrolled in.
-- The INSERT goes through but we detect the duplicate and roll back.
-- Uses: ROLLBACK

SELECT '=== SCENARIO 2: BEFORE ===' AS step;
SELECT COUNT(*) AS enrollment_count FROM stg_enrollments;
SELECT enrollment_id, student_id, course_id, enrollment_status
FROM stg_enrollments WHERE student_id = '14' AND course_id = '3';

BEGIN;

    -- Attempt to enroll student_id=14 into course_id=3
    -- This pair already exists — intentional to demonstrate ROLLBACK
    INSERT INTO stg_enrollments
        (enrollment_id, student_id, course_id,
         enrolled_on, enrollment_status, final_grade)
    VALUES
        (9999, '14', '3', DATE('now'), 'active', NULL);

    -- In a real app the duplicate check happens before the INSERT.
    -- Here we show what a ROLLBACK looks like when the duplicate is detected.

ROLLBACK;

SELECT '=== SCENARIO 2: AFTER (ROLLED BACK) ===' AS step;
SELECT COUNT(*) AS enrollment_count FROM stg_enrollments;
SELECT enrollment_id, student_id, course_id, enrollment_status
FROM stg_enrollments WHERE student_id = '14' AND course_id = '3';

-- Expected result: enrollment_id=9999 does NOT appear.
-- Row count is the same as before the transaction.
-- ROLLBACK undoes the INSERT completely — the original record for (14, 3) is untouched.


-- SCENARIO 3: Regrade resolution with SAVEPOINT
-- Step 1: mark the request as approved.
-- SAVEPOINT set after step 1.
-- Step 2: update the submission score.
-- If the score update fails or is invalid → ROLLBACK TO SAVEPOINT (keeps step 1).
-- If both are fine → full COMMIT.
-- Uses: SAVEPOINT + ROLLBACK TO SAVEPOINT + COMMIT

SELECT '=== SCENARIO 3: BEFORE ===' AS step;
SELECT request_id, submission_id, request_status, resolved_at
FROM stg_regrade_requests WHERE request_id = '5';
SELECT submission_id, score, status
FROM stg_submissions WHERE submission_id = (
    SELECT submission_id FROM stg_regrade_requests WHERE request_id = '5'
);

BEGIN;

    -- Step 1: mark the regrade request as approved
    UPDATE stg_regrade_requests
    SET request_status = 'approved',
        resolved_at    = DATETIME('now')
    WHERE request_id = '5'
      AND request_status = 'pending';

    -- Savepoint after the status update
    -- If the score update below fails, we can roll back just that part
    -- while keeping the status change.
    SAVEPOINT after_status_update;

    -- Step 2: update submission score to regraded value (80, up from 60)
    -- The AND condition ensures 80 doesn't exceed the problem's max_score
    UPDATE stg_submissions
    SET score = 80
    WHERE submission_id = (
        SELECT submission_id FROM stg_regrade_requests WHERE request_id = '5'
    )
    AND 80 <= (
        SELECT CAST(p.max_score AS INTEGER)
        FROM problems p
        JOIN stg_submissions sub ON p.problem_id = sub.problem_id
        JOIN stg_regrade_requests rr ON sub.submission_id = rr.submission_id
        WHERE rr.request_id = '5'
    );

    -- If the score update returned 0 rows (80 > max_score), partial rollback:
    --   ROLLBACK TO SAVEPOINT after_status_update;
    --   COMMIT;
    -- This keeps request_status='approved' but leaves score unchanged.
    -- For this run we assume the update is valid and commit everything.

COMMIT;

SELECT '=== SCENARIO 3: AFTER (COMMITTED) ===' AS step;
SELECT request_id, submission_id, request_status, resolved_at
FROM stg_regrade_requests WHERE request_id = '5';
SELECT submission_id, score, status
FROM stg_submissions WHERE submission_id = (
    SELECT submission_id FROM stg_regrade_requests WHERE request_id = '5'
);

-- COMMIT path: request_status='approved', score updated to 80.
-- ROLLBACK TO SAVEPOINT path: request_status='approved' kept, score unchanged.
-- The savepoint lets us undo only the risky second step while keeping the first.
