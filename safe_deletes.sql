-- safe_deletes.sql
-- Task 2: Safe DELETE operations
-- All deletes run on staging copies. Originals are never touched.
-- Run against: codejudge_raw.db

PRAGMA foreign_keys = ON;

-- Setup: staging copies

DROP TABLE IF EXISTS stg_enrollments;
CREATE TABLE stg_enrollments AS SELECT * FROM enrollments;

DROP TABLE IF EXISTS stg_raw_student_import;
CREATE TABLE stg_raw_student_import AS SELECT * FROM raw_student_import;


-- DELETE 1: Remove duplicate enrollment records
-- Some (student_id, course_id) pairs appear more than once.
-- Strategy: keep the earliest enrollment_id per pair, delete the rest.

SELECT '=== DELETE 1: IDENTIFY DUPLICATES ===' AS step;
SELECT enrollment_id, student_id, course_id, enrolled_on, enrollment_status
FROM stg_enrollments
WHERE enrollment_id NOT IN (
    SELECT MIN(enrollment_id)
    FROM stg_enrollments
    GROUP BY student_id, course_id
)
ORDER BY student_id, course_id;

SELECT '=== DELETE 1: ROW COUNT BEFORE ===' AS step;
SELECT COUNT(*) AS rows_before FROM stg_enrollments;

DELETE FROM stg_enrollments
WHERE enrollment_id NOT IN (
    SELECT MIN(enrollment_id)
    FROM stg_enrollments
    GROUP BY student_id, course_id
);

SELECT '=== DELETE 1: ROW COUNT AFTER ===' AS step;
SELECT COUNT(*) AS rows_after FROM stg_enrollments;

SELECT '=== DELETE 1: VERIFY NO DUPLICATES ===' AS step;
SELECT student_id, course_id, COUNT(*) AS cnt
FROM stg_enrollments
GROUP BY student_id, course_id
HAVING COUNT(*) > 1;

-- The subquery returns exactly one enrollment_id per (student_id, course_id) pair —
-- the earliest one. Only later duplicates get deleted.
-- Students with a single enrollment are never touched:
-- MIN of one value equals itself, so it's always IN the subquery result.


-- DELETE 2: Remove reviewed-and-failed rows from raw_student_import
-- Rows marked import_status='failed' with a non-empty import_notes have been
-- reviewed and confirmed as non-promotable. Safe to clean up now.

SELECT '=== DELETE 2: IDENTIFY FAILED ROWS ===' AS step;
SELECT raw_row_id, roll_number, full_name, import_status, import_notes
FROM stg_raw_student_import
WHERE import_status = 'failed'
  AND import_notes IS NOT NULL
  AND TRIM(import_notes) != ''
ORDER BY raw_row_id;

SELECT '=== DELETE 2: ROW COUNT BEFORE ===' AS step;
SELECT COUNT(*) AS rows_before FROM stg_raw_student_import;

DELETE FROM stg_raw_student_import
WHERE import_status = 'failed'
  AND import_notes IS NOT NULL
  AND TRIM(import_notes) != '';

SELECT '=== DELETE 2: ROW COUNT AFTER ===' AS step;
SELECT COUNT(*) AS rows_after FROM stg_raw_student_import;

SELECT '=== DELETE 2: REMAINING ROWS BY STATUS ===' AS step;
SELECT import_status, COUNT(*) AS cnt
FROM stg_raw_student_import
GROUP BY import_status;

-- Two AND conditions protect against accidental deletion:
-- 1. import_status = 'failed' — 'pending' and 'imported' rows are never touched.
-- 2. import_notes must be non-empty — a failed row without a note hasn't been
--    reviewed yet and shouldn't be deleted until it has been annotated.


-- Records intentionally NOT deleted and why:

-- Orphan submissions (submission_id=1890, student_id=999):
--   Not deleted here. Moved to staging_orphan_submissions in Part 3.
--   The submission has linked test_results rows. Deleting it without
--   resolving those FK children first would leave orphaned test_results.
--   Fix the student_id reference first, then decide what to do with the submission.

-- Regrade_requests with student_id mismatch:
--   Not deleted. Flagged to staging_regrade_conflicts in Part 3.
--   Audit records shouldn't be silently removed. A human needs to confirm
--   which field is wrong before any deletion happens.
