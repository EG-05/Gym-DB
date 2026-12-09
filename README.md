# Iron Beast Gym – CS 341 Group 9

Front-desk and management web app for a small gym (members, memberships, payments,
attendance, trainer sessions, equipment, reports) on PostgreSQL.

Stack: Node.js 18+ · Express 4 · EJS templates · node-postgres (`pg`)

## Connect to your Neon project (Neon CLI)
Run these in this folder (Windows PowerShell or any terminal):
```
npm install
npx neonctl@latest auth                     # opens the browser to sign in to Neon
npx neonctl@latest link --org-id org-polished-breeze-45898485 --project-id weathered-boat-00952401
npx neonctl@latest env pull                 # writes the connection string to .env
npm run db:setup                            # loads db/gym_db.sql into Neon
npm start                                   # http://localhost:3000
```
`.env` must contain a line `DATABASE_URL=...` (rename the variable if the CLI used another name).
`.env` holds the database password: it is in `.gitignore`, never commit or share it.

## Run locally
1. Load the database: `psql "<connection string>" -f ../sql/gym_db.sql`
   (or paste `gym_db.sql` into the Neon SQL Editor and click Run).
2. `npm install`
3. `DATABASE_URL="<connection string>" npm start` and open http://localhost:3000

Windows PowerShell: `$env:DATABASE_URL="<connection string>"; npm start`

## Deploy for free (no credit card)
Database on **Neon** (neon.com, Free plan) + app on **Vercel** (vercel.com, Hobby plan):
- Vercel → Add New → Project → import this repo (Framework Preset: Express, detected automatically)
- Environment variable `DATABASE_URL` = Neon connection string → Deploy

`server.js` exports the Express app (`module.exports = app`) for Vercel and listens on a port only when run with `npm start`.
See `Deployment_Guide.pdf` for the full step-by-step guide.

## Files
- `server.js` – routes (one per screen/action), connection pool, error handling
- `queries.js` – every SQL statement the app runs (parameterized: `$1, $2 …`)
- `views/` – EJS pages · `public/style.css` – styling
- `setup-db.js` – `npm run db:setup` loads `db/gym_db.sql` into DATABASE_URL
- `load-env.js` – reads `.env` for local development
