// Loads db/gym_db.sql (schema, procedures, triggers, views, sample data)
// into the database in DATABASE_URL.   Usage:  npm run db:setup
const fs = require('fs');
const path = require('path');
require('./load-env');
const { Client } = require('pg');

const url = process.env.DATABASE_URL;
if (!url) { console.error('DATABASE_URL is not set (put it in .env or the environment).'); process.exit(1); }
const isLocal = /localhost|127\.0\.0\.1/.test(url);
const client = new Client({ connectionString: url, ssl: isLocal ? false : { rejectUnauthorized: false } });

(async () => {
  await client.connect();
  client.on('notice', () => {}); // hide "does not exist, skipping" notices
  await client.query(fs.readFileSync(path.join(__dirname, 'db', 'gym_db.sql'), 'utf8'));
  const r = await client.query('SELECT (SELECT COUNT(*) FROM member) AS members, (SELECT COUNT(*) FROM v_active_members) AS active');
  console.log(`Database ready: ${r.rows[0].members} members, ${r.rows[0].active} with an active membership.`);
  await client.end();
})().catch((e) => { console.error('Setup failed:', e.message); process.exit(1); });
