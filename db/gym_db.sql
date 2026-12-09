/* =====================================================================
   CS 341 Database Systems  |  Fall 2026  |  Group 9
   Gym & Personal Training Studio  (OLTP database)
   Team: Ayesha Arif (31597), Arwa Mahmood (31631), S. Eshaal Gardezi (30868)

   DBMS   : PostgreSQL 14+  (tested on PostgreSQL 16)
   Run    : psql "<connection-string>" -f gym_db.sql
            (or paste the whole file into the Neon / Supabase SQL editor)

   The script is re-runnable: it drops and recreates all of its own
   tables, views, procedures and triggers. It contains, in order:
     PART A  Relational schema + normalization (3NF) justification
     PART B  DDL: tables, keys, constraints, indexes
     PART C  Triggers
     PART D  Stored procedures
     PART E  Views (reports)
     PART F  Sample data
     PART G  Quick test calls (commented out / safe to run)
   ===================================================================== */


/* =====================================================================
   PART A.  RELATIONAL SCHEMA  (PK = *underlined*, shown here as [PK];
                                FK shown as -> referenced table)
   =====================================================================

   member          ( [member_id], first_name, last_name, email UNIQUE NULL,
                     phone, dob, gender, join_date, fitness_goals, status )

   plan            ( [plan_id], plan_name UNIQUE, duration_days, price,
                     requires_trainer, description )

   trainer         ( [trainer_id], first_name, last_name, email UNIQUE, phone,
                     specialization, commission_rate, hire_date )

   membership      ( [membership_id], member_id -> member, plan_id -> plan,
                     trainer_id -> trainer NULL, start_date, end_date, status )

   payment         ( [payment_id], membership_id -> membership, payment_type,
                     amount, payment_method, payment_date, status )

   attendance      ( [attendance_id], member_id -> member,
                     check_in_time, check_out_time NULL )

   equipment       ( [equipment_id], equipment_name, category, purchase_date,
                     condition, status, last_maintenance_date )

   session         ( [session_id], trainer_id -> trainer, member_id -> member,
                     session_name, session_date, start_time, end_time,
                     capacity, status )
                     UNIQUE (trainer_id, session_date, start_time)

   session_equipment ( [session_id -> session, equipment_id -> equipment] )
                     (resolves the M:N "Session uses Equipment" relationship)

   Changes from the Milestone-1 schema (made during normalization):
     1. payment.member_id was REMOVED. In Milestone 1, Payment stored both
        member_id and membership_id. Because membership_id -> member_id,
        payment_id -> membership_id -> member_id is a transitive dependency
        (violates 3NF, and allows a payment whose member does not match its
        membership). The member is now reached through membership.
     2. membership.trainer_id (nullable FK) was ADDED, and plan.requires_trainer
        was ADDED. The interview said trainers earn 50% of personal-training
        fees; without knowing which trainer a training membership belongs to,
        the trainer-earnings report cannot be computed.
     3. A session_equipment junction table implements the M:N relationship.


   NORMALIZATION (1NF -> 2NF -> 3NF)
   ---------------------------------
   1NF  Every attribute is atomic and single-valued:
        - name is split into first_name / last_name;
        - age is NOT stored, dob is stored (age is derived, avoids update anomaly);
        - the "equipment used by a session" multi-valued attribute is moved
          to its own table session_equipment (one row per session/equipment);
        - every table has a primary key; no repeating groups.

   2NF  All tables except session_equipment have a single-column surrogate
        key, so a partial dependency (non-key attribute depending on part
        of a composite key) is impossible. session_equipment has a composite
        key (session_id, equipment_id) and NO non-key attributes, so it is
        trivially in 2NF. => Every relation is in 2NF.

   3NF  No non-key attribute depends on another non-key attribute.
        Functional dependencies (only the key determines the rest):
          member:      member_id  -> first_name, last_name, email, phone, dob,
                                     gender, join_date, fitness_goals, status
                       email      -> member_id  (email is a candidate key, so
                                     this does not break 3NF)
          plan:        plan_id    -> plan_name, duration_days, price,
                                     requires_trainer, description
                       plan_name  -> plan_id    (candidate key)
          trainer:     trainer_id -> all trainer attributes (email = candidate key)
          membership:  membership_id -> member_id, plan_id, trainer_id,
                                     start_date, end_date, status
                       Price and duration are NOT copied into membership; they
                       live only in plan (plan_id -> price). end_date is stored
                       because it is a business fact that can be changed
                       (extensions, freezes), so it is not functionally
                       determined by start_date + plan.
          payment:     payment_id -> membership_id, payment_type, amount,
                                     payment_method, payment_date, status
                       amount is stored per payment (registration fee, partial
                       payments, discounts) and is not determined by plan_id.
                       member_id removed (see change 1) -> no transitive FD.
          attendance:  attendance_id -> member_id, check_in_time, check_out_time
          equipment:   equipment_id  -> all equipment attributes
          session:     session_id -> trainer_id, member_id, session_name,
                                     session_date, start_time, end_time,
                                     capacity, status
                       (trainer_id, session_date, start_time) -> session_id
                       is a candidate key (UNIQUE), so it does not break 3NF.
        Trainer / member names are never repeated in session, payment or
        attendance; only their keys are. Therefore every relation is in 3NF
        (and, since every determinant above is a candidate key, also BCNF).
   ===================================================================== */


/* =====================================================================
   PART B.  DDL
   ===================================================================== */
-- Clean start: drop old objects so the script can be re-run safely.
-- (Tables use the default "public" schema, so no search_path setup is needed
--  on Neon, Supabase or a local server.)
DROP VIEW IF EXISTS v_active_members, v_daily_revenue, v_monthly_attendance,
    v_trainer_earnings, v_outstanding_payments, v_equipment_maintenance_due,
    v_trainer_schedule CASCADE;
DROP TABLE IF EXISTS session_equipment, session, attendance, payment,
    membership, equipment, trainer, plan, member CASCADE;
DROP PROCEDURE IF EXISTS sp_register_member, sp_renew_membership, sp_record_payment,
    sp_settle_payment, sp_check_in, sp_check_out, sp_book_session,
    sp_log_maintenance, sp_daily_maintenance;
DROP FUNCTION IF EXISTS fn_membership_defaults, fn_attendance_check,
    fn_session_equipment_check, fn_session_no_overlap, fn_payment_flag_member,
    fn_equipment_status, fn_membership_activate_member CASCADE;

-- ---------- MEMBER ----------
CREATE TABLE member (
    member_id      INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    first_name     VARCHAR(50)  NOT NULL,
    last_name      VARCHAR(50)  NOT NULL,
    email          VARCHAR(100) UNIQUE,                       -- optional (interview)
    phone          VARCHAR(15)  NOT NULL UNIQUE,
    dob            DATE         NOT NULL,
    gender         VARCHAR(10)  NOT NULL,
    join_date      DATE         NOT NULL DEFAULT CURRENT_DATE,
    fitness_goals  TEXT,
    status         VARCHAR(10)  NOT NULL DEFAULT 'Active',
    CONSTRAINT chk_member_email  CHECK (email IS NULL OR email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    CONSTRAINT chk_member_phone  CHECK (phone ~ '^\+?[0-9]{10,13}$'),
    CONSTRAINT chk_member_gender CHECK (gender IN ('Male','Female','Other')),
    CONSTRAINT chk_member_dob    CHECK (dob > DATE '1900-01-01' AND dob < join_date),
    CONSTRAINT chk_member_status CHECK (status IN ('Active','Inactive','Suspended'))
);

-- ---------- PLAN ----------
CREATE TABLE plan (
    plan_id          INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    plan_name        VARCHAR(50)   NOT NULL UNIQUE,
    duration_days    INTEGER       NOT NULL,
    price            NUMERIC(10,2) NOT NULL,
    requires_trainer BOOLEAN       NOT NULL DEFAULT FALSE,
    description      TEXT,
    CONSTRAINT chk_plan_duration CHECK (duration_days > 0),
    CONSTRAINT chk_plan_price    CHECK (price >= 0)
);

-- ---------- TRAINER ----------
CREATE TABLE trainer (
    trainer_id       INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    first_name       VARCHAR(50)  NOT NULL,
    last_name        VARCHAR(50)  NOT NULL,
    email            VARCHAR(100) UNIQUE,
    phone            VARCHAR(15)  NOT NULL UNIQUE,
    specialization   VARCHAR(100),
    commission_rate  NUMERIC(4,3) NOT NULL DEFAULT 0.500,      -- 50/50 split
    hire_date        DATE         NOT NULL DEFAULT CURRENT_DATE,
    CONSTRAINT chk_trainer_phone      CHECK (phone ~ '^\+?[0-9]{10,13}$'),
    CONSTRAINT chk_trainer_commission CHECK (commission_rate BETWEEN 0 AND 1)
);

-- ---------- MEMBERSHIP ----------
CREATE TABLE membership (
    membership_id  INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id      INTEGER     NOT NULL REFERENCES member(member_id)
                               ON UPDATE CASCADE ON DELETE CASCADE,
    plan_id        INTEGER     NOT NULL REFERENCES plan(plan_id)
                               ON UPDATE CASCADE ON DELETE RESTRICT,
    trainer_id     INTEGER              REFERENCES trainer(trainer_id)
                               ON UPDATE CASCADE ON DELETE SET NULL,
    start_date     DATE        NOT NULL DEFAULT CURRENT_DATE,
    end_date       DATE        NOT NULL,                   -- filled by trigger if omitted
    status         VARCHAR(10) NOT NULL DEFAULT 'Active',
    CONSTRAINT chk_membership_dates  CHECK (end_date > start_date),          -- rule 10
    CONSTRAINT chk_membership_status CHECK (status IN ('Active','Renewed','Expired','Cancelled'))
);
-- Business rule 1: at most ONE active membership per member
CREATE UNIQUE INDEX uq_one_active_membership
    ON membership(member_id) WHERE status = 'Active';
CREATE INDEX idx_membership_member ON membership(member_id);
CREATE INDEX idx_membership_plan   ON membership(plan_id);

-- ---------- PAYMENT ----------
CREATE TABLE payment (
    payment_id      INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    membership_id   INTEGER       NOT NULL REFERENCES membership(membership_id)
                                  ON UPDATE CASCADE ON DELETE RESTRICT,   -- keep audit trail
    payment_type    VARCHAR(15)   NOT NULL,
    amount          NUMERIC(10,2) NOT NULL,
    payment_method  VARCHAR(15)   NOT NULL DEFAULT 'Cash',
    payment_date    DATE          NOT NULL DEFAULT CURRENT_DATE,
    status          VARCHAR(10)   NOT NULL DEFAULT 'Paid',
    CONSTRAINT chk_payment_amount CHECK (amount > 0),                         -- rule 9
    CONSTRAINT chk_payment_type   CHECK (payment_type IN ('Registration','Membership')),
    CONSTRAINT chk_payment_method CHECK (payment_method IN ('Cash','Card','Bank Transfer')),
    CONSTRAINT chk_payment_status CHECK (status IN ('Paid','Pending','Overdue'))
);
CREATE INDEX idx_payment_membership ON payment(membership_id);
CREATE INDEX idx_payment_date       ON payment(payment_date);

-- ---------- ATTENDANCE ----------
CREATE TABLE attendance (
    attendance_id   INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id       INTEGER   NOT NULL REFERENCES member(member_id)
                              ON UPDATE CASCADE ON DELETE CASCADE,
    check_in_time   TIMESTAMP NOT NULL DEFAULT LOCALTIMESTAMP(0),
    check_out_time  TIMESTAMP,                                    -- NULL while inside
    CONSTRAINT chk_attendance_times CHECK (check_out_time IS NULL OR check_out_time > check_in_time)
);
CREATE INDEX idx_attendance_member  ON attendance(member_id);
CREATE INDEX idx_attendance_checkin ON attendance(check_in_time);

-- ---------- EQUIPMENT ----------
CREATE TABLE equipment (
    equipment_id           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_name         VARCHAR(100) NOT NULL,
    category               VARCHAR(50)  NOT NULL,
    purchase_date          DATE,
    condition              VARCHAR(10)  NOT NULL DEFAULT 'Good',
    status                 VARCHAR(20)  NOT NULL DEFAULT 'Available',
    last_maintenance_date  DATE,
    CONSTRAINT chk_equipment_condition CHECK (condition IN ('New','Good','Fair','Poor','Broken')),
    CONSTRAINT chk_equipment_status    CHECK (status IN ('Available','Under Maintenance')),
    CONSTRAINT chk_equipment_maint     CHECK (last_maintenance_date IS NULL
                                              OR purchase_date IS NULL
                                              OR last_maintenance_date >= purchase_date)
);

-- ---------- SESSION ----------
CREATE TABLE session (
    session_id    INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    trainer_id    INTEGER     NOT NULL REFERENCES trainer(trainer_id)
                              ON UPDATE CASCADE ON DELETE RESTRICT,
    member_id     INTEGER     NOT NULL REFERENCES member(member_id)
                              ON UPDATE CASCADE ON DELETE CASCADE,
    session_name  VARCHAR(100) NOT NULL,
    session_date  DATE        NOT NULL,
    start_time    TIME        NOT NULL,
    end_time      TIME        NOT NULL,
    capacity      INTEGER     NOT NULL DEFAULT 1,
    status        VARCHAR(10) NOT NULL DEFAULT 'Scheduled',
    CONSTRAINT uq_trainer_slot      UNIQUE (trainer_id, session_date, start_time),   -- rule 5
    CONSTRAINT chk_session_times    CHECK (end_time > start_time),
    CONSTRAINT chk_session_capacity CHECK (capacity BETWEEN 1 AND 30),
    CONSTRAINT chk_session_status   CHECK (status IN ('Scheduled','Completed','Cancelled'))
);
CREATE INDEX idx_session_member ON session(member_id);

-- ---------- SESSION_EQUIPMENT (M:N) ----------
CREATE TABLE session_equipment (
    session_id    INTEGER NOT NULL REFERENCES session(session_id)
                          ON UPDATE CASCADE ON DELETE CASCADE,
    equipment_id  INTEGER NOT NULL REFERENCES equipment(equipment_id)
                          ON UPDATE CASCADE ON DELETE CASCADE,
    PRIMARY KEY (session_id, equipment_id)
);


/* =====================================================================
   PART C.  TRIGGERS
   ===================================================================== */

-- C1. Membership: fill end_date from plan duration, and require a trainer
--     for personal-training plans.  (BEFORE INSERT OR UPDATE)
CREATE OR REPLACE FUNCTION fn_membership_defaults() RETURNS TRIGGER AS $$
DECLARE
    v_days     INTEGER;
    v_trainer  BOOLEAN;
BEGIN
    SELECT duration_days, requires_trainer INTO v_days, v_trainer
    FROM plan WHERE plan_id = NEW.plan_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan % does not exist', NEW.plan_id;
    END IF;

    IF NEW.end_date IS NULL THEN
        NEW.end_date := NEW.start_date + v_days;
    END IF;

    IF v_trainer AND NEW.trainer_id IS NULL THEN
        RAISE EXCEPTION 'Plan % requires a trainer to be assigned', NEW.plan_id;
    END IF;
    IF NOT v_trainer THEN
        NEW.trainer_id := NULL;          -- plain gym plans have no trainer
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_membership_defaults
BEFORE INSERT OR UPDATE OF plan_id, start_date, end_date, trainer_id ON membership
FOR EACH ROW EXECUTE FUNCTION fn_membership_defaults();


-- C2. Business rule 8: a member cannot check in without a valid membership,
--     while suspended (unpaid dues), or while already checked in.
CREATE OR REPLACE FUNCTION fn_attendance_check() RETURNS TRIGGER AS $$
DECLARE
    v_status VARCHAR(10);
BEGIN
    SELECT status INTO v_status FROM member WHERE member_id = NEW.member_id;
    IF v_status = 'Suspended' THEN
        RAISE EXCEPTION 'Check-in refused: member % is suspended (overdue payment)', NEW.member_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM membership m
                   WHERE m.member_id = NEW.member_id
                     AND m.status <> 'Cancelled'
                     AND NEW.check_in_time::date BETWEEN m.start_date AND m.end_date) THEN
        RAISE EXCEPTION 'Check-in refused: member % has no valid membership on %',
                        NEW.member_id, NEW.check_in_time::date;
    END IF;

    IF EXISTS (SELECT 1 FROM attendance a
               WHERE a.member_id = NEW.member_id AND a.check_out_time IS NULL) THEN
        RAISE EXCEPTION 'Member % is already checked in', NEW.member_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_attendance_check
BEFORE INSERT ON attendance
FOR EACH ROW EXECUTE FUNCTION fn_attendance_check();


-- C3. Business rule 7: equipment Under Maintenance cannot be assigned to a session.
CREATE OR REPLACE FUNCTION fn_session_equipment_check() RETURNS TRIGGER AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM equipment
               WHERE equipment_id = NEW.equipment_id
                 AND status = 'Under Maintenance') THEN
        RAISE EXCEPTION 'Equipment % is under maintenance and cannot be assigned', NEW.equipment_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_session_equipment_check
BEFORE INSERT OR UPDATE ON session_equipment
FOR EACH ROW EXECUTE FUNCTION fn_session_equipment_check();


-- C4. Business rule 5 (extended): the UNIQUE constraint stops two sessions at
--     the same start time; this trigger also stops OVERLAPPING sessions
--     (e.g. 17:00-18:00 and 17:30-18:30) for the same trainer.
CREATE OR REPLACE FUNCTION fn_session_no_overlap() RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status <> 'Cancelled' AND EXISTS (
        SELECT 1 FROM session s
        WHERE s.trainer_id   = NEW.trainer_id
          AND s.session_date = NEW.session_date
          AND s.status      <> 'Cancelled'
          AND s.session_id  <> COALESCE(NEW.session_id, -1)
          AND NEW.start_time < s.end_time
          AND NEW.end_time   > s.start_time) THEN
        RAISE EXCEPTION 'Trainer % is already booked between % and % on %',
                        NEW.trainer_id, NEW.start_time, NEW.end_time, NEW.session_date;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_session_no_overlap
BEFORE INSERT OR UPDATE ON session
FOR EACH ROW EXECUTE FUNCTION fn_session_no_overlap();


-- C5. Unpaid dues: when a payment becomes Overdue the member is Suspended;
--     when the member has no Overdue payments left, they are re-activated.
CREATE OR REPLACE FUNCTION fn_payment_flag_member() RETURNS TRIGGER AS $$
DECLARE
    v_member INTEGER;
BEGIN
    SELECT member_id INTO v_member FROM membership WHERE membership_id = NEW.membership_id;

    IF NEW.status = 'Overdue' THEN
        UPDATE member SET status = 'Suspended' WHERE member_id = v_member;
    ELSIF NOT EXISTS (SELECT 1 FROM payment p JOIN membership m USING (membership_id)
                      WHERE m.member_id = v_member AND p.status = 'Overdue') THEN
        UPDATE member SET status = 'Active'
        WHERE member_id = v_member AND status = 'Suspended';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_payment_flag_member
AFTER INSERT OR UPDATE OF status ON payment
FOR EACH ROW EXECUTE FUNCTION fn_payment_flag_member();


-- C6. Equipment status follows maintenance: a Poor/Broken condition puts it
--     Under Maintenance; recording a new maintenance date makes it Available.
CREATE OR REPLACE FUNCTION fn_equipment_status() RETURNS TRIGGER AS $$
BEGIN
    IF NEW.condition IN ('Poor','Broken') THEN
        NEW.status := 'Under Maintenance';
    ELSIF TG_OP = 'UPDATE'
          AND NEW.last_maintenance_date IS DISTINCT FROM OLD.last_maintenance_date THEN
        NEW.status := 'Available';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_equipment_status
BEFORE INSERT OR UPDATE ON equipment
FOR EACH ROW EXECUTE FUNCTION fn_equipment_status();


-- C7. Registering a membership re-activates an Inactive member.
CREATE OR REPLACE FUNCTION fn_membership_activate_member() RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status = 'Active' THEN
        UPDATE member SET status = 'Active'
        WHERE member_id = NEW.member_id AND status = 'Inactive';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_membership_activate_member
AFTER INSERT ON membership
FOR EACH ROW EXECUTE FUNCTION fn_membership_activate_member();


/* =====================================================================
   PART D.  STORED PROCEDURES   (call with CALL ...; INOUT params return ids)
   ===================================================================== */

-- D1. Register a new member: member + first membership + registration fee
--     + first plan fee, all in ONE transaction (all-or-nothing).
CREATE OR REPLACE PROCEDURE sp_register_member(
    p_first_name     VARCHAR,
    p_last_name      VARCHAR,
    p_email          VARCHAR,
    p_phone          VARCHAR,
    p_dob            DATE,
    p_gender         VARCHAR,
    p_fitness_goals  TEXT,
    p_plan_id        INTEGER,
    p_trainer_id     INTEGER,
    p_payment_method VARCHAR,
    INOUT p_member_id     INTEGER DEFAULT NULL,
    INOUT p_membership_id INTEGER DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    c_registration_fee CONSTANT NUMERIC := 5000;   -- one-time fee (interview)
    v_price NUMERIC;
BEGIN
    IF age(CURRENT_DATE, p_dob) < INTERVAL '14 years' THEN
        RAISE EXCEPTION 'Member must be at least 14 years old';
    END IF;

    SELECT price INTO v_price FROM plan WHERE plan_id = p_plan_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan % does not exist', p_plan_id;
    END IF;

    INSERT INTO member(first_name, last_name, email, phone, dob, gender, fitness_goals)
    VALUES (p_first_name, p_last_name, NULLIF(p_email,''), p_phone, p_dob, p_gender, p_fitness_goals)
    RETURNING member_id INTO p_member_id;

    INSERT INTO membership(member_id, plan_id, trainer_id, start_date)
    VALUES (p_member_id, p_plan_id, p_trainer_id, CURRENT_DATE)
    RETURNING membership_id INTO p_membership_id;

    INSERT INTO payment(membership_id, payment_type, amount, payment_method, status)
    VALUES (p_membership_id, 'Registration', c_registration_fee, p_payment_method, 'Paid'),
           (p_membership_id, 'Membership',   v_price,            p_payment_method, 'Paid');
END;
$$;


-- D2. Renew a membership. The current Active membership becomes 'Renewed'
--     (it stays valid until its own end_date) and the new one starts the day
--     after it ends (or today if it already ended). Payment is recorded.
CREATE OR REPLACE PROCEDURE sp_renew_membership(
    p_member_id      INTEGER,
    p_plan_id        INTEGER,
    p_trainer_id     INTEGER,
    p_payment_method VARCHAR,
    p_paid_now       BOOLEAN DEFAULT TRUE,
    INOUT p_membership_id INTEGER DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    v_last_end DATE;
    v_start    DATE;
    v_price    NUMERIC;
BEGIN
    SELECT price INTO v_price FROM plan WHERE plan_id = p_plan_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan % does not exist', p_plan_id;
    END IF;

    SELECT max(end_date) INTO v_last_end
    FROM membership WHERE member_id = p_member_id AND status <> 'Cancelled';

    v_start := GREATEST(CURRENT_DATE, COALESCE(v_last_end + 1, CURRENT_DATE));

    UPDATE membership SET status = CASE WHEN end_date < CURRENT_DATE THEN 'Expired' ELSE 'Renewed' END
    WHERE member_id = p_member_id AND status = 'Active';

    INSERT INTO membership(member_id, plan_id, trainer_id, start_date)
    VALUES (p_member_id, p_plan_id, p_trainer_id, v_start)
    RETURNING membership_id INTO p_membership_id;

    INSERT INTO payment(membership_id, payment_type, amount, payment_method, status)
    VALUES (p_membership_id, 'Membership', v_price, p_payment_method,
            CASE WHEN p_paid_now THEN 'Paid' ELSE 'Pending' END);
END;
$$;


-- D3. Record a payment against a membership.
CREATE OR REPLACE PROCEDURE sp_record_payment(
    p_membership_id  INTEGER,
    p_payment_type   VARCHAR,
    p_amount         NUMERIC,
    p_payment_method VARCHAR,
    p_status         VARCHAR DEFAULT 'Paid',
    INOUT p_payment_id INTEGER DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM membership WHERE membership_id = p_membership_id) THEN
        RAISE EXCEPTION 'Membership % does not exist', p_membership_id;
    END IF;
    INSERT INTO payment(membership_id, payment_type, amount, payment_method, status)
    VALUES (p_membership_id, p_payment_type, p_amount, p_payment_method, p_status)
    RETURNING payment_id INTO p_payment_id;
END;
$$;


-- D4. Settle (mark Paid) a pending / overdue payment. The payment trigger
--     re-activates the member automatically when no overdue dues remain.
CREATE OR REPLACE PROCEDURE sp_settle_payment(p_payment_id INTEGER, p_method VARCHAR DEFAULT 'Cash')
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE payment
    SET status = 'Paid', payment_method = p_method, payment_date = CURRENT_DATE
    WHERE payment_id = p_payment_id AND status <> 'Paid';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment % not found or already paid', p_payment_id;
    END IF;
END;
$$;


-- D5. Check a member in (the trigger validates membership / suspension).
CREATE OR REPLACE PROCEDURE sp_check_in(p_member_id INTEGER, INOUT p_attendance_id INTEGER DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO attendance(member_id) VALUES (p_member_id)
    RETURNING attendance_id INTO p_attendance_id;
END;
$$;


-- D6. Check a member out (closes their open attendance record).
CREATE OR REPLACE PROCEDURE sp_check_out(p_member_id INTEGER)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE attendance SET check_out_time = GREATEST(LOCALTIMESTAMP(0), check_in_time + INTERVAL '1 second')
    WHERE member_id = p_member_id AND check_out_time IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Member % is not checked in', p_member_id;
    END IF;
END;
$$;


-- D7. Book a personal-training session (overlap trigger prevents double booking).
CREATE OR REPLACE PROCEDURE sp_book_session(
    p_trainer_id   INTEGER,
    p_member_id    INTEGER,
    p_session_name VARCHAR,
    p_session_date DATE,
    p_start_time   TIME,
    p_end_time     TIME,
    INOUT p_session_id INTEGER DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_session_date < CURRENT_DATE THEN
        RAISE EXCEPTION 'Cannot book a session in the past';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM membership
                   WHERE member_id = p_member_id AND status IN ('Active','Renewed')
                     AND p_session_date BETWEEN start_date AND end_date) THEN
        RAISE EXCEPTION 'Member % has no valid membership on %', p_member_id, p_session_date;
    END IF;
    INSERT INTO session(trainer_id, member_id, session_name, session_date, start_time, end_time)
    VALUES (p_trainer_id, p_member_id, p_session_name, p_session_date, p_start_time, p_end_time)
    RETURNING session_id INTO p_session_id;
END;
$$;


-- D8. Log equipment maintenance (trigger sets status back to Available).
CREATE OR REPLACE PROCEDURE sp_log_maintenance(p_equipment_id INTEGER, p_condition VARCHAR DEFAULT 'Good')
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE equipment
    SET last_maintenance_date = CURRENT_DATE, condition = p_condition
    WHERE equipment_id = p_equipment_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Equipment % not found', p_equipment_id;
    END IF;
END;
$$;


-- D9. Daily housekeeping (run once a day, e.g. from the Dashboard button):
--     expire ended memberships, mark members with no valid membership Inactive,
--     and flag Pending payments older than p_grace_days as Overdue.
CREATE OR REPLACE PROCEDURE sp_daily_maintenance(
    p_grace_days INTEGER DEFAULT 7,
    INOUT p_expired INTEGER DEFAULT 0,
    INOUT p_overdue INTEGER DEFAULT 0)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE membership SET status = 'Expired'
    WHERE status IN ('Active','Renewed') AND end_date < CURRENT_DATE;
    GET DIAGNOSTICS p_expired = ROW_COUNT;

    UPDATE member mb SET status = 'Inactive'
    WHERE mb.status = 'Active'
      AND NOT EXISTS (SELECT 1 FROM membership m
                      WHERE m.member_id = mb.member_id AND m.status IN ('Active','Renewed'));

    UPDATE payment SET status = 'Overdue'
    WHERE status = 'Pending' AND payment_date < CURRENT_DATE - p_grace_days;
    GET DIAGNOSTICS p_overdue = ROW_COUNT;
END;
$$;


/* =====================================================================
   PART E.  VIEWS (management reports)
   ===================================================================== */

-- E1. Members with a currently valid membership
CREATE OR REPLACE VIEW v_active_members AS
SELECT mb.member_id,
       mb.first_name || ' ' || mb.last_name AS member_name,
       mb.phone, mb.status AS member_status,
       p.plan_name, m.start_date, m.end_date,
       (m.end_date - CURRENT_DATE)          AS days_left,
       t.first_name || ' ' || t.last_name   AS trainer_name
FROM member mb
JOIN membership m ON m.member_id = mb.member_id AND m.status = 'Active'
JOIN plan p       ON p.plan_id = m.plan_id
LEFT JOIN trainer t ON t.trainer_id = m.trainer_id
WHERE m.end_date >= CURRENT_DATE;

-- E2. Revenue per day (paid payments only)
CREATE OR REPLACE VIEW v_daily_revenue AS
SELECT payment_date,
       SUM(amount) FILTER (WHERE payment_type = 'Registration') AS registration_revenue,
       SUM(amount) FILTER (WHERE payment_type = 'Membership')   AS membership_revenue,
       SUM(amount)                                              AS total_revenue,
       COUNT(*)                                                 AS payments
FROM payment
WHERE status = 'Paid'
GROUP BY payment_date;

-- E3. Visits per member per month
CREATE OR REPLACE VIEW v_monthly_attendance AS
SELECT date_trunc('month', a.check_in_time)::date AS month,
       mb.member_id,
       mb.first_name || ' ' || mb.last_name        AS member_name,
       COUNT(*)                                    AS visits,
       ROUND(AVG(EXTRACT(EPOCH FROM (a.check_out_time - a.check_in_time)) / 60)) AS avg_minutes
FROM attendance a
JOIN member mb ON mb.member_id = a.member_id
GROUP BY 1, 2, 3;

-- E4. Trainer earnings: commission on PAID personal-training fees, per month
CREATE OR REPLACE VIEW v_trainer_earnings AS
SELECT t.trainer_id,
       t.first_name || ' ' || t.last_name          AS trainer_name,
       date_trunc('month', p.payment_date)::date   AS month,
       COUNT(DISTINCT m.member_id)                 AS clients,
       SUM(p.amount)                               AS training_revenue,
       ROUND(SUM(p.amount) * t.commission_rate, 2) AS trainer_earnings
FROM trainer t
JOIN membership m ON m.trainer_id = t.trainer_id
JOIN payment p    ON p.membership_id = m.membership_id
WHERE p.status = 'Paid' AND p.payment_type = 'Membership'
GROUP BY t.trainer_id, trainer_name, month, t.commission_rate;

-- E5. Pending / overdue dues with member contact (for follow-up)
CREATE OR REPLACE VIEW v_outstanding_payments AS
SELECT p.payment_id, mb.member_id,
       mb.first_name || ' ' || mb.last_name AS member_name, mb.phone,
       pl.plan_name, p.payment_type, p.amount, p.payment_date, p.status,
       (CURRENT_DATE - p.payment_date) AS days_outstanding
FROM payment p
JOIN membership m  ON m.membership_id = p.membership_id
JOIN member mb     ON mb.member_id = m.member_id
JOIN plan pl       ON pl.plan_id = m.plan_id
WHERE p.status IN ('Pending','Overdue');

-- E6. Equipment needing attention (not serviced in 7 days or under maintenance)
CREATE OR REPLACE VIEW v_equipment_maintenance_due AS
SELECT equipment_id, equipment_name, category, condition, status,
       last_maintenance_date,
       CURRENT_DATE - last_maintenance_date AS days_since_service
FROM equipment
WHERE status = 'Under Maintenance'
   OR last_maintenance_date IS NULL
   OR last_maintenance_date < CURRENT_DATE - 7;

-- E7. Trainer schedule (upcoming, with equipment list)
CREATE OR REPLACE VIEW v_trainer_schedule AS
SELECT s.session_id, s.session_date, s.start_time, s.end_time, s.status,
       s.session_name,
       t.trainer_id, t.first_name || ' ' || t.last_name AS trainer_name,
       mb.member_id, mb.first_name || ' ' || mb.last_name AS member_name,
       COALESCE(string_agg(e.equipment_name, ', ' ORDER BY e.equipment_name), '-') AS equipment
FROM session s
JOIN trainer t ON t.trainer_id = s.trainer_id
JOIN member mb ON mb.member_id = s.member_id
LEFT JOIN session_equipment se ON se.session_id = s.session_id
LEFT JOIN equipment e          ON e.equipment_id = se.equipment_id
GROUP BY s.session_id, t.trainer_id, mb.member_id;


/* =====================================================================
   PART F.  SAMPLE DATA
   Dates are relative to CURRENT_DATE so the reports always look "live".
   ===================================================================== */

INSERT INTO plan (plan_name, duration_days, price, requires_trainer, description) VALUES
 ('Monthly Gym',        30,  5000, FALSE, 'Unlimited gym access for one month'),
 ('Quarterly Gym',      90, 14000, FALSE, 'Unlimited gym access for three months'),
 ('Annual Gym',        365, 50000, FALSE, 'Unlimited gym access for one year'),
 ('Personal Training',  30, 15000, TRUE,  'Full personal training with an assigned trainer'),
 ('Guidance Only',      30,  6000, TRUE,  'Workout plan and guidance from a trainer');

INSERT INTO trainer (first_name, last_name, email, phone, specialization, commission_rate, hire_date) VALUES
 ('Muhammad', 'Talha', 'talha@ironbeast.pk', '03001234567', 'Strength & Bodybuilding', 0.500, DATE '2021-03-01'),
 ('Hamza',    'Iqbal', 'hamza@ironbeast.pk', '03111234567', 'Weight Loss & Conditioning', 0.500, DATE '2023-06-15');

INSERT INTO equipment (equipment_name, category, purchase_date, condition, last_maintenance_date) VALUES
 ('Treadmill T1',          'Cardio',     DATE '2022-01-10', 'Good', CURRENT_DATE - 3),
 ('Treadmill T2',          'Cardio',     DATE '2022-01-10', 'Fair', CURRENT_DATE - 12),
 ('Stationary Bike',       'Cardio',     DATE '2023-02-05', 'Good', CURRENT_DATE - 2),
 ('Flat Bench Press',      'Strength',   DATE '2021-08-20', 'Good', CURRENT_DATE - 5),
 ('Squat Rack',            'Strength',   DATE '2021-08-20', 'Good', CURRENT_DATE - 6),
 ('Cable Crossover',       'Strength',   DATE '2022-11-01', 'Poor', CURRENT_DATE - 20),
 ('Dumbbell Set 5-40kg',   'Free Weights', DATE '2021-08-20', 'Good', CURRENT_DATE - 1),
 ('Leg Press Machine',     'Strength',   DATE '2024-04-12', 'New',  CURRENT_DATE - 4);
-- 'Cable Crossover' (Poor) is set to 'Under Maintenance' automatically by trigger C6.

INSERT INTO member (first_name, last_name, email, phone, dob, gender, join_date, fitness_goals) VALUES
 ('Ali',     'Raza',     'ali.raza@gmail.com',    '03211111111', DATE '1998-04-12', 'Male',   CURRENT_DATE - 120, 'Muscle gain, push/pull/legs split'),
 ('Sara',    'Khan',     'sara.khan@gmail.com',   '03212222222', DATE '2000-09-03', 'Female', CURRENT_DATE - 95,  'Weight loss, target 60 kg'),
 ('Bilal',   'Ahmed',    NULL,                    '03213333333', DATE '1995-01-25', 'Male',   CURRENT_DATE - 80,  'Strength, bench 100 kg'),
 ('Fatima',  'Noor',     'fatima.noor@yahoo.com', '03214444444', DATE '2002-12-14', 'Female', CURRENT_DATE - 70,  'General fitness'),
 ('Usman',   'Tariq',    NULL,                    '03215555555', DATE '1990-06-30', 'Male',   CURRENT_DATE - 65,  'Weight loss'),
 ('Hira',    'Saleem',   'hira.s@gmail.com',      '03216666666', DATE '1999-02-18', 'Female', CURRENT_DATE - 50,  'Toning and flexibility'),
 ('Danish',  'Malik',    NULL,                    '03217777777', DATE '2001-07-07', 'Male',   CURRENT_DATE - 45,  'Muscle gain'),
 ('Zainab',  'Hussain',  'zainab.h@gmail.com',    '03218888888', DATE '1997-11-21', 'Female', CURRENT_DATE - 40,  'Post-injury rehab'),
 ('Omar',    'Farooq',   NULL,                    '03219999999', DATE '1993-03-09', 'Male',   CURRENT_DATE - 35,  'Endurance, 10k run'),
 ('Ayesha',  'Siddiqui', 'ayesha.sid@gmail.com',  '03331234567', DATE '2003-05-28', 'Female', CURRENT_DATE - 30,  'Weight loss'),
 ('Hassan',  'Javed',    NULL,                    '03339876543', DATE '1996-10-02', 'Male',   CURRENT_DATE - 20,  'Strength'),
 ('Mehwish', 'Anwar',    'mehwish.a@gmail.com',   '03451112233', DATE '1994-08-16', 'Female', CURRENT_DATE - 10,  'General fitness');

-- Memberships (end_date left NULL -> trigger C1 fills it from plan duration).
-- Member 1 has an older, already-expired membership plus a current one.
INSERT INTO membership (member_id, plan_id, trainer_id, start_date, status) VALUES
 (1,  1, NULL, CURRENT_DATE - 120, 'Expired'),   -- 1  old monthly plan
 (1,  2, NULL, CURRENT_DATE - 25,  'Active'),    -- 2  Ali: quarterly
 (2,  4, 2,    CURRENT_DATE - 15,  'Active'),    -- 3  Sara: PT with Hamza
 (3,  4, 1,    CURRENT_DATE - 10,  'Active'),    -- 4  Bilal: PT with Talha
 (4,  1, NULL, CURRENT_DATE - 5,   'Active'),    -- 5  Fatima: monthly
 (5,  5, 2,    CURRENT_DATE - 20,  'Active'),    -- 6  Usman: guidance with Hamza
 (6,  1, NULL, CURRENT_DATE - 50,  'Expired'),   -- 7  Hira: expired (cannot check in)
 (7,  4, 1,    CURRENT_DATE - 3,   'Active'),    -- 8  Danish: PT with Talha
 (8,  5, 1,    CURRENT_DATE - 12,  'Active'),    -- 9  Zainab: guidance with Talha
 (9,  3, NULL, CURRENT_DATE - 35,  'Active'),    -- 10 Omar: annual
 (10, 1, NULL, CURRENT_DATE - 28,  'Active'),    -- 11 Ayesha: monthly, ends in 2 days
 (11, 1, NULL, CURRENT_DATE - 20,  'Active'),    -- 12 Hassan: monthly (has overdue fee)
 (12, 1, NULL, CURRENT_DATE - 10,  'Active');    -- 13 Mehwish: monthly (pending fee)

UPDATE member SET status = 'Inactive' WHERE member_id = 6;   -- Hira: no valid membership

-- Attendance history (inserted BEFORE overdue payments so trigger C2 accepts it)
INSERT INTO attendance (member_id, check_in_time, check_out_time)
SELECT v.member_id,
       (CURRENT_DATE - v.days_ago) + v.t_in,
       (CURRENT_DATE - v.days_ago) + v.t_in + v.dur
FROM (VALUES
 (1, 1, TIME '18:05', INTERVAL '75 min'), (1, 3, TIME '18:10', INTERVAL '80 min'),
 (1, 5, TIME '17:55', INTERVAL '70 min'), (1, 8, TIME '18:20', INTERVAL '60 min'),
 (2, 1, TIME '17:00', INTERVAL '60 min'), (2, 2, TIME '17:05', INTERVAL '55 min'),
 (2, 4, TIME '17:10', INTERVAL '65 min'), (3, 1, TIME '19:00', INTERVAL '90 min'),
 (3, 2, TIME '19:10', INTERVAL '85 min'), (3, 6, TIME '19:05', INTERVAL '95 min'),
 (4, 1, TIME '07:30', INTERVAL '45 min'), (4, 3, TIME '07:35', INTERVAL '50 min'),
 (5, 2, TIME '20:00', INTERVAL '60 min'), (5, 9, TIME '20:15', INTERVAL '55 min'),
 (7, 1, TIME '18:30', INTERVAL '70 min'), (7, 2, TIME '18:40', INTERVAL '75 min'),
 (8, 4, TIME '16:00', INTERVAL '40 min'), (9, 1, TIME '06:30', INTERVAL '60 min'),
 (9, 7, TIME '06:35', INTERVAL '65 min'), (10, 2, TIME '17:30', INTERVAL '60 min'),
 (11, 3, TIME '21:00', INTERVAL '50 min'), (12, 2, TIME '08:00', INTERVAL '45 min'),
 (6, 40, TIME '18:00', INTERVAL '60 min')          -- Hira, while her membership was valid
) AS v(member_id, days_ago, t_in, dur);

-- Payments (registration fee + plan fees)
INSERT INTO payment (membership_id, payment_type, amount, payment_method, payment_date, status) VALUES
 (1,  'Registration',  5000, 'Cash',          CURRENT_DATE - 120, 'Paid'),
 (1,  'Membership',    5000, 'Cash',          CURRENT_DATE - 120, 'Paid'),
 (2,  'Membership',   14000, 'Bank Transfer', CURRENT_DATE - 25,  'Paid'),
 (3,  'Registration',  5000, 'Cash',          CURRENT_DATE - 95,  'Paid'),
 (3,  'Membership',   15000, 'Cash',          CURRENT_DATE - 15,  'Paid'),
 (4,  'Registration',  5000, 'Cash',          CURRENT_DATE - 80,  'Paid'),
 (4,  'Membership',   15000, 'Card',          CURRENT_DATE - 10,  'Paid'),
 (5,  'Registration',  5000, 'Cash',          CURRENT_DATE - 70,  'Paid'),
 (5,  'Membership',    5000, 'Cash',          CURRENT_DATE - 5,   'Paid'),
 (6,  'Registration',  5000, 'Cash',          CURRENT_DATE - 65,  'Paid'),
 (6,  'Membership',    6000, 'Cash',          CURRENT_DATE - 20,  'Paid'),
 (7,  'Registration',  5000, 'Cash',          CURRENT_DATE - 50,  'Paid'),
 (7,  'Membership',    5000, 'Cash',          CURRENT_DATE - 50,  'Paid'),
 (8,  'Registration',  5000, 'Cash',          CURRENT_DATE - 45,  'Paid'),
 (8,  'Membership',   15000, 'Bank Transfer', CURRENT_DATE - 3,   'Paid'),
 (9,  'Registration',  5000, 'Card',          CURRENT_DATE - 40,  'Paid'),
 (9,  'Membership',    6000, 'Card',          CURRENT_DATE - 12,  'Paid'),
 (10, 'Registration',  5000, 'Cash',          CURRENT_DATE - 35,  'Paid'),
 (10, 'Membership',   50000, 'Bank Transfer', CURRENT_DATE - 35,  'Paid'),
 (11, 'Registration',  5000, 'Cash',          CURRENT_DATE - 28,  'Paid'),
 (11, 'Membership',    5000, 'Cash',          CURRENT_DATE - 28,  'Paid'),
 (12, 'Registration',  5000, 'Cash',          CURRENT_DATE - 20,  'Paid'),
 (12, 'Membership',    5000, 'Cash',          CURRENT_DATE - 20,  'Overdue'),  -- Hassan -> Suspended (trigger C5)
 (13, 'Registration',  5000, 'Cash',          CURRENT_DATE - 10,  'Paid'),
 (13, 'Membership',    5000, 'Cash',          CURRENT_DATE - 3,   'Pending');

-- Two members are inside the gym right now (open check-ins)
INSERT INTO attendance (member_id, check_in_time)
VALUES (1, LOCALTIMESTAMP(0) - INTERVAL '30 min'),
       (3, LOCALTIMESTAMP(0) - INTERVAL '15 min');

-- Personal-training sessions (past = Completed, upcoming = Scheduled)
INSERT INTO session (trainer_id, member_id, session_name, session_date, start_time, end_time, status) VALUES
 (2, 2, 'Fat-loss circuit',       CURRENT_DATE - 2, TIME '17:00', TIME '18:00', 'Completed'),
 (1, 3, 'Chest & triceps (push)', CURRENT_DATE - 1, TIME '17:00', TIME '18:00', 'Completed'),
 (1, 7, 'Back & biceps (pull)',   CURRENT_DATE - 1, TIME '18:00', TIME '19:00', 'Completed'),
 (1, 3, 'Legs',                   CURRENT_DATE + 1, TIME '17:00', TIME '18:00', 'Scheduled'),
 (2, 2, 'Cardio intervals',       CURRENT_DATE + 1, TIME '17:00', TIME '18:00', 'Scheduled'),
 (1, 7, 'Push day',               CURRENT_DATE + 2, TIME '18:00', TIME '19:00', 'Scheduled'),
 (1, 8, 'Rehab mobility',         CURRENT_DATE + 2, TIME '17:00', TIME '17:45', 'Scheduled'),
 (2, 5, 'Guidance check-in',      CURRENT_DATE + 3, TIME '18:00', TIME '18:30', 'Scheduled');

INSERT INTO session_equipment (session_id, equipment_id) VALUES
 (1, 1), (1, 3), (2, 4), (2, 7), (3, 7), (4, 5), (4, 8), (5, 1), (5, 3), (6, 4), (6, 7), (7, 3);


/* =====================================================================
   PART G.  QUICK TESTS  (uncomment to try; each failing one shows a rule)
   =====================================================================
-- SELECT * FROM v_active_members;
-- SELECT * FROM v_daily_revenue ORDER BY payment_date DESC;
-- SELECT * FROM v_trainer_earnings;
-- SELECT * FROM v_outstanding_payments;
-- SELECT * FROM v_equipment_maintenance_due;
-- SELECT * FROM v_trainer_schedule WHERE session_date >= CURRENT_DATE;

-- CALL sp_register_member('Nida','Shah',NULL,'03001112222','2001-01-01','Female',
--                         'Weight loss',1,NULL,'Cash',NULL,NULL);
-- CALL sp_check_in(6, NULL);          -- fails: Hira's membership has expired (rule 8)
-- CALL sp_check_in(11, NULL);         -- fails: Hassan is suspended (overdue fee)
-- CALL sp_settle_payment(23, 'Cash'); -- Hassan pays -> trigger re-activates him
-- INSERT INTO session_equipment VALUES (4, 6);   -- fails: equipment under maintenance (rule 7)
-- CALL sp_book_session(1, 3, 'Overlap test', CURRENT_DATE + 1, '17:30', '18:30', NULL); -- fails: overlap
-- INSERT INTO payment(membership_id,payment_type,amount) VALUES (2,'Membership',0);     -- fails: rule 9
   ===================================================================== */
