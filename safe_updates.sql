-- safe_updates.sql
-- Task 1: Safe UPDATE operations
-- All updates run on staging copies — originals are never touched.
-- Run against: codejudge_raw.db

PRAGMA foreign_keys = ON;

-- Setup: staging copies used across this file

DROP TABLE IF EXISTS stg_students;
CREATE TABLE stg_students AS SELECT * FROM students;

DROP TABLE IF EXISTS stg_submissions;
CREATE TABLE stg_submissions AS SELECT * FROM submissions;

DROP TABLE IF EXISTS stg_operation_requests;
CREATE TABLE stg_operation_requests AS SELECT * FROM operation_requests;

DROP TABLE IF EXISTS stg_enrollments;
CREATE TABLE stg_enrollments AS SELECT * FROM enrollments;


-- UPDATE 1: Fix invalid or missing email addresses
-- Some emails are NULL, blank, or missing '@'
-- Setting a placeholder so the record stays but is clearly flagged

SELECT '=== UPDATE 1: BEFORE ===' AS step;
SELECT student_id, full_name, email
FROM stg_students
WHERE email IS NULL
   OR TRIM(email) = ''
   OR email NOT LIKE '%@%';

UPDATE stg_students
SET email = 'INVALID_EMAIL_NEEDS_REVIEW_' || student_id || '@placeholder.invalid'
WHERE email IS NULL
   OR TRIM(email) = ''
   OR email NOT LIKE '%@%';

SELECT '=== UPDATE 1: AFTER ===' AS step;
SELECT student_id, full_name, email
FROM stg_students
WHERE email LIKE 'INVALID_EMAIL_NEEDS_REVIEW_%';

-- The WHERE covers NULL, blank, and missing '@' — all explicitly broken cases.
-- A valid email like "user@domain.com" won't match any of these conditions.


-- UPDATE 2: Cap scores that exceed the problem's max_score
-- Each row is compared against its own problem's max_score via a correlated subquery

SELECT '=== UPDATE 2: BEFORE ===' AS step;
SELECT sub.submission_id,
       sub.student_id,
       sub.problem_id,
       CAST(sub.score AS REAL)      AS current_score,
       CAST(p.max_score AS INTEGER) AS max_allowed
FROM stg_submissions sub
JOIN problems p ON sub.problem_id = p.problem_id
WHERE CAST(sub.score AS REAL) > CAST(p.max_score AS INTEGER);

UPDATE stg_submissions
SET score = (
    SELECT p.max_score
    FROM problems p
    WHERE p.problem_id = stg_submissions.problem_id
)
WHERE CAST(score AS REAL) > (
    SELECT CAST(p.max_score AS INTEGER)
    FROM problems p
    WHERE p.problem_id = stg_submissions.problem_id
);

SELECT '=== UPDATE 2: AFTER ===' AS step;
SELECT sub.submission_id,
       CAST(sub.score AS REAL)      AS corrected_score,
       CAST(p.max_score AS INTEGER) AS max_allowed
FROM stg_submissions sub
JOIN problems p ON sub.problem_id = p.problem_id
WHERE CAST(sub.score AS REAL) > CAST(p.max_score AS INTEGER);

-- The correlated subquery ties each row to its own problem's limit.
-- Only rows where score > max_score are touched. Rows at or below the limit are safe.


-- UPDATE 3: Normalize submission status casing
-- Values like 'ACCEPTED', 'WRONG ANSWER', 'tle' should be 'Accepted', 'Wrong Answer', 'TLE'

SELECT '=== UPDATE 3: BEFORE ===' AS step;
SELECT DISTINCT status, COUNT(*) AS cnt
FROM stg_submissions
WHERE status NOT IN ('Accepted','Wrong Answer','TLE','MLE','CE','RE','Pending')
GROUP BY status;

UPDATE stg_submissions SET status = 'Accepted'
    WHERE UPPER(TRIM(status)) = 'ACCEPTED';

UPDATE stg_submissions SET status = 'Wrong Answer'
    WHERE UPPER(TRIM(status)) IN ('WRONG ANSWER','WRONGANSWER','WRONG_ANSWER');

UPDATE stg_submissions SET status = 'TLE'
    WHERE UPPER(TRIM(status)) IN ('TLE','TIME LIMIT EXCEEDED','TIME_LIMIT_EXCEEDED');

UPDATE stg_submissions SET status = 'MLE'
    WHERE UPPER(TRIM(status)) IN ('MLE','MEMORY LIMIT EXCEEDED','MEMORY_LIMIT_EXCEEDED');

UPDATE stg_submissions SET status = 'CE'
    WHERE UPPER(TRIM(status)) IN ('CE','COMPILATION ERROR','COMPILATION_ERROR');

UPDATE stg_submissions SET status = 'RE'
    WHERE UPPER(TRIM(status)) IN ('RE','RUNTIME ERROR','RUNTIME_ERROR');

UPDATE stg_submissions SET status = 'Pending'
    WHERE UPPER(TRIM(status)) = 'PENDING';

SELECT '=== UPDATE 3: AFTER ===' AS step;
SELECT DISTINCT status, COUNT(*) AS cnt
FROM stg_submissions
GROUP BY status
ORDER BY cnt DESC;

-- Each UPDATE targets known variant strings using UPPER(TRIM(...)).
-- Already-correct values that technically match (e.g. 'Accepted' → UPPER = 'ACCEPTED')
-- are just set to the same value, so it's effectively a no-op for those rows.
-- No semantic meaning changes — only formatting is corrected.


-- UPDATE 4: Stamp executed_at for approved-but-unexecuted operation requests
-- Business rule: if approval_status='approved' and executed_at is NULL, mark it as done now.

SELECT '=== UPDATE 4: BEFORE ===' AS step;
SELECT operation_id, requested_by, operation_type, target_table,
       approval_status, executed_at
FROM stg_operation_requests
WHERE approval_status = 'approved'
  AND (executed_at IS NULL OR TRIM(executed_at) = '');

UPDATE stg_operation_requests
SET executed_at = DATETIME('now')
WHERE approval_status = 'approved'
  AND (executed_at IS NULL OR TRIM(executed_at) = '');

SELECT '=== UPDATE 4: AFTER ===' AS step;
SELECT operation_id, requested_by, operation_type,
       approval_status, executed_at
FROM stg_operation_requests
WHERE approval_status = 'approved'
ORDER BY operation_id;

-- Two AND conditions: must be 'approved' AND must have no timestamp yet.
-- Pending/rejected rows are excluded by condition 1.
-- Already-executed rows are excluded by condition 2.
-- Only rows that are approved but not yet actioned get updated.
