
USE sen_307;

-- =====================================================================
-- PART 1: VIEW (student_course_summary)
-- =====================================================================
CREATE OR REPLACE VIEW student_course_summary AS
SELECT
    s.student_id,
    s.matric_no,
    s.full_name,
    COUNT(e.course_id) AS total_courses
FROM Student s
LEFT JOIN Enrolment e ON s.student_id = e.student_id
GROUP BY s.student_id, s.matric_no, s.full_name;

-- View all students ordered by course count
SELECT * FROM student_course_summary ORDER BY total_courses DESC;

-- Students enrolled in 3 or more courses
SELECT * FROM student_course_summary WHERE total_courses >= 3 ORDER BY total_courses DESC;

/*
Why a VIEW is better than copying the same JOIN into every query:
1. Single source of truth: The JOIN and aggregation logic lives in one place. If the schema
   or business definition changes, you update the view once instead of hunting down every query.
2. Reduced duplication & fewer bugs: Reusing the view prevents copy-paste mistakes, inconsistent
   GROUP BY clauses, or mismatched JOIN conditions across reports and application queries.
3. Cleaner queries & access control: Callers can query simple columns without needing direct
   access to underlying tables or repeating complex SQL.
*/

-- =====================================================================
-- PART 2: STORED PROCEDURE (enroll_student)
-- =====================================================================
DROP PROCEDURE IF EXISTS enroll_student;
DELIMITER //

CREATE PROCEDURE enroll_student (
    IN p_student_id INT,
    IN p_course_id INT
)
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM Enrolment
        WHERE student_id = p_student_id
          AND course_id = p_course_id
    ) THEN
        INSERT INTO Enrolment (student_id, course_id)
        VALUES (p_student_id, p_course_id);
        SELECT 'Enrolment successful' AS message;
    ELSE
        SELECT 'Student is already registered for this course' AS message;
    END IF;
END //

DELIMITER ;

-- Test 1: Valid enrolment (adjust student_id and course_id to match a pair not yet enrolled)
CALL enroll_student(19, 2);

-- Test 2: Duplicate enrolment (same student and course -> should report already registered)
CALL enroll_student(19, 2);

-- =====================================================================
-- PART 3: TRIGGER (trg_enrolment_capacity - max 40 per session)
-- =====================================================================
DROP TRIGGER IF EXISTS trg_enrolment_capacity;
DELIMITER //

CREATE TRIGGER trg_enrolment_capacity
BEFORE INSERT ON Enrolment
FOR EACH ROW
BEGIN
    DECLARE current_count INT;

    SELECT COUNT(*)
    INTO current_count
    FROM Enrolment
    WHERE course_id = NEW.course_id
      AND academic_session = NEW.academic_session;

    IF current_count >= 40 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Enrolment rejected: course has reached its maximum capacity of 40 students';
    END IF;
END //

DELIMITER ;

-- =====================================================================
-- PART 4: TESTING THE TRIGGER & CLEANUP
-- =====================================================================

-- 1. Create 40 temporary test students
SET SESSION cte_max_recursion_depth = 1000;

INSERT INTO Student (matric_no, full_name)
WITH RECURSIVE seq (n) AS (
    SELECT 1
    UNION ALL
    SELECT n + 1 FROM seq WHERE n < 40
)
SELECT
    CONCAT('CAP', LPAD(n, 4, '0')),
    CONCAT('Capacity Test', n)
FROM seq;

-- 2. Fill course 3 up to exactly 40 students
-- (Note: if your Enrolment table requires academic_session to be non-null and isn't
-- defaulted automatically, include academic_session in the INSERT below to match your schema.)
SET @needed = 40 - (SELECT COUNT(*) FROM Enrolment WHERE course_id = 3);

PREPARE fill FROM
'INSERT INTO Enrolment (student_id, course_id)
 SELECT student_id, 3
 FROM Student
 WHERE matric_no LIKE ''CAP%''
 ORDER BY student_id
 LIMIT ?';

EXECUTE fill USING @needed;
DEALLOCATE PREPARE fill;

SELECT COUNT(*) AS students_in_course_3
FROM Enrolment
WHERE course_id = 3;

-- 3. Attempt a 41st enrolment through the procedure (expect Error 1644)
CALL enroll_student((SELECT student_id FROM Student WHERE matric_no = 'CAP0040'), 3);

-- 4. Clean up temporary test data
SET SQL_SAFE_UPDATES = 0;

DELETE FROM Enrolment
WHERE student_id IN (
    SELECT student_id FROM Student WHERE matric_no LIKE 'CAP%'
);

DELETE FROM Student
WHERE matric_no LIKE 'CAP%';

SET SQL_SAFE_UPDATES = 1;