// Iron Beast Gym - front-desk & management web app
// Node.js + Express (server) + EJS (HTML templates) + node-postgres (pg)
const express = require('express');
const path = require('path');
const { Pool, types } = require('pg');
types.setTypeParser(1082, (v) => v); // return DATE columns as 'YYYY-MM-DD' text (no timezone shift)
const Q = require('./queries');

// Local development: read DATABASE_URL from .env (Render sets it in the dashboard)
require('./load-env');

// ---------- Database connection ----------
// DATABASE_URL looks like: postgresql://user:password@host/dbname?sslmode=require
const connectionString = process.env.DATABASE_URL || 'postgresql://gym:gym@localhost:5432/gymdb';
const isLocal = /localhost|127\.0\.0\.1/.test(connectionString);
const pool = new Pool({
  connectionString,
  ssl: isLocal ? false : { rejectUnauthorized: false }, // cloud databases (Neon) require SSL
  max: 5,
});
const db = (sql, params = []) => pool.query(sql, params);

// ---------- Express setup ----------
const app = express();
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, 'views'));
app.use(express.urlencoded({ extended: false }));
app.use(express.static(path.join(__dirname, 'public')));
app.use((req, res, next) => {
  res.locals.ok = req.query.ok || '';
  res.locals.err = req.query.err || '';
  res.locals.path = req.path;
  res.locals.fmtDate = (d) => (!d ? '-' : typeof d === 'string' ? d : d.toLocaleDateString('en-CA'));
  res.locals.fmtTime = (d) => (d ? new Date(d).toTimeString().slice(0, 5) : '-');
  res.locals.pkr = (n) => (n == null ? '-' : 'PKR ' + Number(n).toLocaleString('en-PK'));
  next();
});

// Wrap async route handlers; on a database error (e.g. a trigger RAISE)
// go back to the page and show the database's message to the user.
const go = (fn) => async (req, res) => {
  try {
    await fn(req, res);
  } catch (e) {
    console.error(e.message);
    let msg = e.message;
    if (e.code === '23503') msg = 'Not allowed: other records still depend on this one (' + e.constraint + '). ' +
      'Payments are kept as an audit trail, so set the record Inactive/Cancelled instead.';
    if (e.code === '23505') msg = 'Duplicate value: ' + (e.detail || e.message);
    if (req.method === 'GET') { // a page failed to load: show the error instead of redirecting (avoids loops)
      return res.status(500).send(`<h2>Database error</h2><p>${msg.replace(/</g, '&lt;')}</p>` +
        '<p>Check that DATABASE_URL is set and that gym_db.sql has been run on that database.</p><p><a href="/">Home</a></p>');
    }
    const back = (req.get('Referer') || '/').split('?')[0];
    res.redirect(back + '?err=' + encodeURIComponent(msg));
  }
};
const back = (req, res, msg) =>
  res.redirect((req.get('Referer') || '/').split('?')[0] + '?ok=' + encodeURIComponent(msg));
const nz = (v) => (v === '' || v === undefined ? null : v); // empty form field -> NULL

// ---------- Dashboard ----------
app.get('/', go(async (req, res) => {
  const [stats, expiring, sessions] = await Promise.all([
    db(Q.dashboardStats), db(Q.expiringSoon), db(Q.todaysSessions)]);
  res.render('dashboard', { s: stats.rows[0], expiring: expiring.rows, sessions: sessions.rows });
}));
app.post('/maintenance', go(async (req, res) => {
  const r = await db(Q.runDailyMaintenance);
  back(req, res, `Daily maintenance done: ${r.rows[0].p_expired} memberships expired, ${r.rows[0].p_overdue} payments flagged overdue`);
}));

// ---------- Members ----------
app.get('/members', go(async (req, res) => {
  const q = req.query.q || '', status = req.query.status || '';
  const r = await db(Q.listMembers, [q, status]);
  res.render('members', { members: r.rows, q, status });
}));
app.get('/members/new', go(async (req, res) => {
  const [plans, trainers] = await Promise.all([db(Q.listPlans), db(Q.trainerOptions)]);
  res.render('member_new', { plans: plans.rows, trainers: trainers.rows });
}));
app.post('/members', go(async (req, res) => {
  const b = req.body;
  const r = await db(Q.registerMember, [b.first_name, b.last_name, nz(b.email), b.phone, b.dob, b.gender,
    b.fitness_goals, b.plan_id, nz(b.trainer_id), b.payment_method]);
  res.redirect(`/members/${r.rows[0].p_member_id}?ok=` + encodeURIComponent('Member registered and fees recorded'));
}));
app.get('/members/:id', go(async (req, res) => {
  const id = req.params.id;
  const [m, ms, pay, att, ses, plans, trainers] = await Promise.all([
    db(Q.getMember, [id]), db(Q.memberMemberships, [id]), db(Q.memberPayments, [id]),
    db(Q.memberAttendance, [id]), db(Q.memberSessions, [id]), db(Q.listPlans), db(Q.trainerOptions)]);
  if (!m.rows.length) return res.status(404).send('Member not found');
  res.render('member_detail', { m: m.rows[0], memberships: ms.rows, payments: pay.rows,
    attendance: att.rows, sessions: ses.rows, plans: plans.rows, trainers: trainers.rows });
}));
app.post('/members/:id/update', go(async (req, res) => {
  const b = req.body;
  await db(Q.updateMember, [req.params.id, b.first_name, b.last_name, b.email, b.phone, b.fitness_goals, b.status]);
  back(req, res, 'Member details updated');
}));
app.post('/members/:id/renew', go(async (req, res) => {
  const b = req.body;
  await db(Q.renewMembership, [req.params.id, b.plan_id, nz(b.trainer_id), b.payment_method, b.paid_now === 'on']);
  back(req, res, 'Membership renewed');
}));
app.post('/memberships/:id/cancel', go(async (req, res) => {
  await db(Q.cancelMembership, [req.params.id]);
  back(req, res, 'Membership cancelled');
}));
app.post('/members/:id/delete', go(async (req, res) => {
  await db(Q.deleteMember, [req.params.id]);
  res.redirect('/members?ok=' + encodeURIComponent('Member deleted'));
}));

// ---------- Payments ----------
app.get('/payments', go(async (req, res) => {
  const [out, recent, ms] = await Promise.all([db(Q.outstandingPayments), db(Q.recentPayments), db(Q.membershipOptions)]);
  res.render('payments', { outstanding: out.rows, recent: recent.rows, memberships: ms.rows });
}));
app.post('/payments', go(async (req, res) => {
  const b = req.body;
  await db(Q.recordPayment, [b.membership_id, b.payment_type, b.amount, b.payment_method, b.status]);
  back(req, res, 'Payment recorded');
}));
app.post('/payments/:id/settle', go(async (req, res) => {
  await db(Q.settlePayment, [req.params.id, req.body.payment_method || 'Cash']);
  back(req, res, 'Payment marked as paid');
}));

// ---------- Attendance ----------
app.get('/attendance', go(async (req, res) => {
  const [inside, today, members] = await Promise.all([db(Q.insideNow), db(Q.todaysAttendance), db(Q.memberOptions)]);
  res.render('attendance', { inside: inside.rows, today: today.rows, members: members.rows });
}));
app.post('/attendance/checkin', go(async (req, res) => {
  await db(Q.checkIn, [req.body.member_id]);
  back(req, res, 'Checked in');
}));
app.post('/attendance/checkout', go(async (req, res) => {
  await db(Q.checkOut, [req.body.member_id]);
  back(req, res, 'Checked out');
}));

// ---------- Sessions ----------
app.get('/sessions', go(async (req, res) => {
  const [s, t, m, e] = await Promise.all([db(Q.upcomingSessions), db(Q.trainerOptions), db(Q.memberOptions), db(Q.availableEquipment)]);
  res.render('sessions', { sessions: s.rows, trainers: t.rows, members: m.rows, equipment: e.rows });
}));
app.post('/sessions', go(async (req, res) => {
  const b = req.body;
  await db(Q.bookSession, [b.trainer_id, b.member_id, b.session_name, b.session_date, b.start_time, b.end_time]);
  back(req, res, 'Session booked');
}));
app.post('/sessions/:id/equipment', go(async (req, res) => {
  await db(Q.assignEquipment, [req.params.id, req.body.equipment_id]);
  back(req, res, 'Equipment assigned');
}));
app.post('/sessions/:id/status', go(async (req, res) => {
  await db(Q.setSessionStatus, [req.params.id, req.body.status]);
  back(req, res, 'Session ' + req.body.status.toLowerCase());
}));
app.post('/sessions/:id/delete', go(async (req, res) => {
  await db(Q.deleteSession, [req.params.id]);
  back(req, res, 'Session deleted');
}));

// ---------- Equipment ----------
app.get('/equipment', go(async (req, res) => {
  const r = await db(Q.listEquipment);
  res.render('equipment', { equipment: r.rows });
}));
app.post('/equipment', go(async (req, res) => {
  const b = req.body;
  await db(Q.addEquipment, [b.equipment_name, b.category, b.purchase_date, b.condition]);
  back(req, res, 'Equipment added');
}));
app.post('/equipment/:id/maintain', go(async (req, res) => {
  await db(Q.logMaintenance, [req.params.id, req.body.condition || 'Good']);
  back(req, res, 'Maintenance logged');
}));
app.post('/equipment/:id/issue', go(async (req, res) => {
  await db(Q.reportIssue, [req.params.id, req.body.condition]);
  back(req, res, 'Issue reported');
}));
app.post('/equipment/:id/delete', go(async (req, res) => {
  await db(Q.deleteEquipment, [req.params.id]);
  back(req, res, 'Equipment deleted');
}));

// ---------- Admin ----------
app.get('/admin', go(async (req, res) => {
  const [p, t] = await Promise.all([db(Q.listPlans), db(Q.listTrainers)]);
  res.render('admin', { plans: p.rows, trainers: t.rows });
}));
app.post('/plans', go(async (req, res) => {
  const b = req.body;
  await db(Q.addPlan, [b.plan_name, b.duration_days, b.price, b.requires_trainer === 'on', b.description]);
  back(req, res, 'Plan added');
}));
app.post('/plans/:id/price', go(async (req, res) => {
  await db(Q.updatePlanPrice, [req.params.id, req.body.price]);
  back(req, res, 'Price updated');
}));
app.post('/plans/:id/delete', go(async (req, res) => {
  await db(Q.deletePlan, [req.params.id]);
  back(req, res, 'Plan deleted');
}));
app.post('/trainers', go(async (req, res) => {
  const b = req.body;
  await db(Q.addTrainer, [b.first_name, b.last_name, b.email, b.phone, b.specialization, b.commission_rate || 0.5]);
  back(req, res, 'Trainer added');
}));
app.post('/trainers/:id/delete', go(async (req, res) => {
  await db(Q.deleteTrainer, [req.params.id]);
  back(req, res, 'Trainer deleted');
}));

// ---------- Reports ----------
app.get('/reports', go(async (req, res) => {
  const [rev, att, earn, eq] = await Promise.all([
    db(Q.reportDailyRevenue), db(Q.reportMonthlyAttendance), db(Q.reportTrainerEarnings), db(Q.reportEquipmentDue)]);
  res.render('reports', { revenue: rev.rows, attendance: att.rows, earnings: earn.rows, equipment: eq.rows });
}));

// Vercel imports this file and runs the exported app as a serverless function.
// Locally (npm start) the file is run directly, so it listens on a port.
module.exports = app;
if (require.main === module) {
  const PORT = process.env.PORT || 3000;
  app.listen(PORT, () => console.log(`Gym app running on http://localhost:${PORT}`));
}
