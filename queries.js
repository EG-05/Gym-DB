// Every SQL statement the application runs, in one place.
// Parameters use PostgreSQL placeholders ($1, $2 ...) so values are never
// concatenated into SQL (prevents SQL injection).
module.exports = {
  // ---------- Dashboard ----------
  dashboardStats: `
    SELECT
      (SELECT COUNT(*) FROM v_active_members)                                AS active_members,
      (SELECT COUNT(*) FROM attendance WHERE check_in_time::date = CURRENT_DATE) AS checkins_today,
      (SELECT COUNT(*) FROM attendance WHERE check_out_time IS NULL)         AS inside_now,
      (SELECT COALESCE(SUM(total_revenue),0) FROM v_daily_revenue
        WHERE date_trunc('month', payment_date) = date_trunc('month', CURRENT_DATE)) AS revenue_month,
      (SELECT COUNT(*) FROM v_outstanding_payments)                          AS outstanding,
      (SELECT COUNT(*) FROM v_equipment_maintenance_due)                     AS equipment_due`,
  expiringSoon: `
    SELECT member_id, member_name, phone, plan_name, end_date, days_left
    FROM v_active_members WHERE days_left <= 7 ORDER BY days_left`,
  todaysSessions: `
    SELECT * FROM v_trainer_schedule
    WHERE session_date = CURRENT_DATE AND status = 'Scheduled' ORDER BY start_time`,
  runDailyMaintenance: `CALL sp_daily_maintenance(7, NULL, NULL)`,

  // ---------- Members ----------
  listMembers: `
    SELECT mb.member_id, mb.first_name || ' ' || mb.last_name AS member_name,
           mb.phone, mb.email, mb.status, p.plan_name, m.end_date
    FROM member mb
    LEFT JOIN membership m ON m.member_id = mb.member_id AND m.status = 'Active'
    LEFT JOIN plan p       ON p.plan_id = m.plan_id
    WHERE ($1 = '' OR mb.first_name || ' ' || mb.last_name ILIKE '%' || $1 || '%' OR mb.phone LIKE '%' || $1 || '%')
      AND ($2 = '' OR mb.status = $2)
    ORDER BY mb.member_id`,
  registerMember: `CALL sp_register_member($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,NULL,NULL)`,
  getMember: `SELECT * FROM member WHERE member_id = $1`,
  memberMemberships: `
    SELECT m.*, p.plan_name, p.price, t.first_name || ' ' || t.last_name AS trainer_name
    FROM membership m JOIN plan p ON p.plan_id = m.plan_id
    LEFT JOIN trainer t ON t.trainer_id = m.trainer_id
    WHERE m.member_id = $1 ORDER BY m.start_date DESC`,
  memberPayments: `
    SELECT p.* FROM payment p JOIN membership m ON m.membership_id = p.membership_id
    WHERE m.member_id = $1 ORDER BY p.payment_date DESC, p.payment_id DESC`,
  memberAttendance: `
    SELECT * FROM attendance WHERE member_id = $1 ORDER BY check_in_time DESC LIMIT 20`,
  memberSessions: `
    SELECT * FROM v_trainer_schedule WHERE member_id = $1 ORDER BY session_date DESC, start_time`,
  updateMember: `
    UPDATE member SET first_name=$2, last_name=$3, email=NULLIF($4,''), phone=$5,
                      fitness_goals=$6, status=$7
    WHERE member_id = $1`,
  deleteMember: `DELETE FROM member WHERE member_id = $1`,
  renewMembership: `CALL sp_renew_membership($1,$2,$3,$4,$5,NULL)`,
  cancelMembership: `UPDATE membership SET status = 'Cancelled' WHERE membership_id = $1`,

  // ---------- Payments ----------
  outstandingPayments: `SELECT * FROM v_outstanding_payments ORDER BY status DESC, days_outstanding DESC`,
  recentPayments: `
    SELECT p.*, mb.member_id, mb.first_name || ' ' || mb.last_name AS member_name
    FROM payment p JOIN membership m ON m.membership_id = p.membership_id
    JOIN member mb ON mb.member_id = m.member_id
    ORDER BY p.payment_date DESC, p.payment_id DESC LIMIT 25`,
  membershipOptions: `
    SELECT m.membership_id, mb.first_name || ' ' || mb.last_name AS member_name, p.plan_name, m.status
    FROM membership m JOIN member mb ON mb.member_id = m.member_id JOIN plan p ON p.plan_id = m.plan_id
    WHERE m.status IN ('Active','Renewed') ORDER BY member_name`,
  recordPayment: `CALL sp_record_payment($1,$2,$3,$4,$5,NULL)`,
  settlePayment: `CALL sp_settle_payment($1,$2)`,

  // ---------- Attendance ----------
  insideNow: `
    SELECT a.attendance_id, a.check_in_time, mb.member_id, mb.first_name || ' ' || mb.last_name AS member_name
    FROM attendance a JOIN member mb ON mb.member_id = a.member_id
    WHERE a.check_out_time IS NULL ORDER BY a.check_in_time`,
  todaysAttendance: `
    SELECT a.*, mb.first_name || ' ' || mb.last_name AS member_name
    FROM attendance a JOIN member mb ON mb.member_id = a.member_id
    WHERE a.check_in_time::date = CURRENT_DATE ORDER BY a.check_in_time DESC`,
  memberOptions: `
    SELECT member_id, first_name || ' ' || last_name AS member_name, phone, status
    FROM member ORDER BY first_name, last_name`,
  checkIn: `CALL sp_check_in($1, NULL)`,
  checkOut: `CALL sp_check_out($1)`,

  // ---------- Sessions ----------
  upcomingSessions: `
    SELECT * FROM v_trainer_schedule
    WHERE session_date >= CURRENT_DATE - 7 ORDER BY session_date, start_time`,
  trainerOptions: `SELECT trainer_id, first_name || ' ' || last_name AS trainer_name FROM trainer ORDER BY 2`,
  availableEquipment: `SELECT equipment_id, equipment_name FROM equipment WHERE status = 'Available' ORDER BY 2`,
  bookSession: `CALL sp_book_session($1,$2,$3,$4,$5,$6,NULL)`,
  assignEquipment: `INSERT INTO session_equipment(session_id, equipment_id) VALUES ($1,$2)`,
  setSessionStatus: `UPDATE session SET status = $2 WHERE session_id = $1`,
  deleteSession: `DELETE FROM session WHERE session_id = $1`,

  // ---------- Equipment ----------
  listEquipment: `
    SELECT e.*, CURRENT_DATE - e.last_maintenance_date AS days_since_service,
           (e.last_maintenance_date IS NULL OR e.last_maintenance_date < CURRENT_DATE - 7) AS service_due
    FROM equipment e ORDER BY e.category, e.equipment_name`,
  addEquipment: `
    INSERT INTO equipment(equipment_name, category, purchase_date, condition, last_maintenance_date)
    VALUES ($1,$2,NULLIF($3,'')::date,$4,CURRENT_DATE)`,
  logMaintenance: `CALL sp_log_maintenance($1,$2)`,
  reportIssue: `UPDATE equipment SET condition = $2 WHERE equipment_id = $1`,
  deleteEquipment: `DELETE FROM equipment WHERE equipment_id = $1`,

  // ---------- Admin: plans & trainers ----------
  listPlans: `
    SELECT p.*, (SELECT COUNT(*) FROM membership m WHERE m.plan_id = p.plan_id AND m.status = 'Active') AS active_count
    FROM plan p ORDER BY p.plan_id`,
  addPlan: `INSERT INTO plan(plan_name, duration_days, price, requires_trainer, description) VALUES ($1,$2,$3,$4,$5)`,
  updatePlanPrice: `UPDATE plan SET price = $2 WHERE plan_id = $1`,
  deletePlan: `DELETE FROM plan WHERE plan_id = $1`,
  listTrainers: `
    SELECT t.*, (SELECT COUNT(*) FROM membership m WHERE m.trainer_id = t.trainer_id AND m.status = 'Active') AS clients
    FROM trainer t ORDER BY t.trainer_id`,
  addTrainer: `
    INSERT INTO trainer(first_name, last_name, email, phone, specialization, commission_rate)
    VALUES ($1,$2,NULLIF($3,''),$4,$5,$6)`,
  deleteTrainer: `DELETE FROM trainer WHERE trainer_id = $1`,

  // ---------- Reports (views) ----------
  reportDailyRevenue: `SELECT * FROM v_daily_revenue WHERE payment_date >= CURRENT_DATE - 30 ORDER BY payment_date DESC`,
  reportMonthlyAttendance: `SELECT * FROM v_monthly_attendance ORDER BY month DESC, visits DESC`,
  reportTrainerEarnings: `SELECT * FROM v_trainer_earnings ORDER BY month DESC, trainer_name`,
  reportEquipmentDue: `SELECT * FROM v_equipment_maintenance_due ORDER BY days_since_service DESC NULLS FIRST`,
};
