# Deploying Trabaho ug Asenso

For the system administrator who will run the system on a server for PESO Cabadbaran. It assumes you are comfortable with a Linux shell, PostgreSQL and a web server. Commands are for **Ubuntu Server 24.04 LTS**; notes for Windows Server are at the end.

> **Status.** The system has passed its automated tests and live tests on a development machine. It has **not yet run in production**. Do a trial deployment, walk through every role in a browser, and get the Data Protection Officer's sign-off (section 9) before real residents register.

---

## 1. What runs where

```
Browser ──https──▶ nginx (443)
                    ├── /            → static web app (Flutter build, files on disk)
                    └── /api/…       → Node.js API on 127.0.0.1:4000
                                          ├── PostgreSQL + PostGIS (localhost:5432)
                                          ├── uploads folder (outside the web root)
                                          └── optional: ML service on 127.0.0.1:8001 (experimental KNN comparison only)
```

- Serve the web app and the API from **the same domain** (for example `https://trabaho.example.gov.ph`). The sign-in cookie is then same-site, and you avoid cross-origin setup.
- Run **one** API process. It also runs the scheduled jobs: hourly expiry of listings and referral reminders, and a one-minute e-mail dispatcher. These jobs are safe against double sending, but there is no need for more than one process at city scale.
- The ML service is optional. Everything works without it; only the administrator's "Experimental KNN comparison" needs it.

## 2. Requirements

| Item | Minimum / notes |
|---|---|
| Server | 2 vCPU, 4 GB RAM, 40 GB disk is a reasonable start for a city pilot (not load-tested; watch usage) |
| OS | Ubuntu Server 24.04 LTS (or Windows Server, see section 11) |
| Node.js | 20 or newer (developed and tested on 24) |
| PostgreSQL | 16 or newer **with PostGIS 3** (developed on PostgreSQL 18 + PostGIS 3.7) |
| nginx | any current version |
| Domain + TLS certificate | required: sign-in cookies are marked `Secure` in production |
| Python 3.11+ | only if you run the ML service |
| Build machine with Flutter 3.35+ | to build the web app (can be your workstation) |
| SMTP account | optional but recommended (password resets, staff setup links, e-mail copies of notifications) |

## 3. Prepare the server

```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y nginx postgresql postgresql-contrib postgis certbot python3-certbot-nginx git
# Node.js 24 LTS from NodeSource (or your organisation's approved source)
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash - && sudo apt install -y nodejs

sudo adduser --system --group --home /opt/trabaho trabaho      # service account, no login
sudo mkdir -p /opt/trabaho /var/lib/trabaho/uploads /var/www/trabaho
sudo chown -R trabaho:trabaho /opt/trabaho /var/lib/trabaho
```

Copy the project to `/opt/trabaho/app` (git clone or archive), then:

```bash
cd /opt/trabaho/app/backend
sudo -u trabaho npm ci --omit=dev
```

## 4. Configure the API

Create `/opt/trabaho/app/backend/.env` (owner `trabaho`, mode `600`). **Never commit it.**

```ini
NODE_ENV=production
PORT=4000
DATABASE_URL=postgres://trabaho_app:<strong password>@localhost:5432/trabaho_ug_asenso
# Generate: node -e "console.log(require('crypto').randomBytes(48).toString('base64url'))"
JWT_ACCESS_SECRET=<48+ random characters>
ACCESS_TOKEN_TTL=15m
REFRESH_TOKEN_TTL_DAYS=14
CORS_ORIGINS=https://trabaho.example.gov.ph
APP_PUBLIC_URL=https://trabaho.example.gov.ph
UPLOAD_DIR=/var/lib/trabaho/uploads
UPLOAD_MAX_MB=5
# Optional ML service: if you set the URL you must set a token too
ML_SERVICE_URL=
ML_SERVICE_TOKEN=
# Optional e-mail
SMTP_HOST=
SMTP_PORT=587
SMTP_USER=
SMTP_PASS=
SMTP_FROM="Trabaho ug Asenso <no-reply@example.gov.ph>"
LOG_LEVEL=info
```

The API **refuses to start in production** if the JWT secret is shorter than 32 characters, if `CORS_ORIGINS` is empty or not https, if `APP_PUBLIC_URL` is not https, or if `ML_SERVICE_URL` is set without `ML_SERVICE_TOKEN`. The error message lists what to fix.

`APP_PUBLIC_URL` is printed in e-mails and on referral slips (the "check this slip" address), so it must be the public address residents and employers can open.

## 5. Create the database

The first command needs the PostgreSQL superuser password **once**. It creates a least-privilege application role and the database, and installs PostGIS and citext. Do not store that password in any file.

```bash
cd /opt/trabaho/app/backend
export PGSUPERPASS='<postgres superuser password>'
sudo -E -u trabaho npm run db:bootstrap
unset PGSUPERPASS

sudo -u trabaho npm run db:setup        # migrations + reference data (idempotent, safe to re-run)
```

- **Do not run `npm run db:seed:demo` on the production server.** It loads demonstration records. They are marked as demo and excluded from statistics, but they do not belong in a live system.
- If the database server is shared with other applications, leave its global configuration and other databases alone. Everything this system needs is inside its own database and role.

### First administrator

No default administrator or password exists. Create the first one from the server shell (password: 12+ characters, letters and numbers):

```bash
export ADMIN_EMAIL='it.admin@example.gov.ph' ADMIN_PASSWORD='<strong password>' ADMIN_NAME='System Administrator'
sudo -E -u trabaho npm run create-admin
unset ADMIN_PASSWORD
```

Then sign in to the web app and create the PESO and barangay staff accounts under **Users → New staff account** (see the [administrator guide](guides/ADMIN_GUIDE.md)).

## 6. Build and install the web app

On the build machine:

```bash
cd frontend
flutter pub get
flutter build web --release --no-web-resources-cdn --dart-define=API_BASE_URL=https://trabaho.example.gov.ph
```

- `API_BASE_URL` is the site address **without** `/api`; the app adds `/api` itself.
- `--no-web-resources-cdn` makes the browser load the rendering engine (CanvasKit) from your server instead of Google's CDN. Fallback fonts for characters missing from the bundled fonts are still fetched from `fonts.gstatic.com`.

Copy the contents of `frontend/build/web/` to `/var/www/trabaho/` on the server.

## 7. Run the services (systemd)

`/etc/systemd/system/trabaho-api.service`:

```ini
[Unit]
Description=Trabaho ug Asenso API
After=network.target postgresql.service

[Service]
User=trabaho
WorkingDirectory=/opt/trabaho/app/backend
ExecStart=/usr/bin/node src/server.js
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/var/lib/trabaho/uploads
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

Optional ML service, `/etc/systemd/system/trabaho-ml.service` (create the virtual environment first: `python3 -m venv .venv && .venv/bin/pip install -r requirements.txt` in `ml_service/`). Use the same token in the API `.env`:

```ini
[Unit]
Description=Trabaho ug Asenso ML service (experimental)
After=network.target

[Service]
User=trabaho
WorkingDirectory=/opt/trabaho/app/ml_service
Environment=ML_SERVICE_TOKEN=<same random token as in the API .env>
ExecStart=/opt/trabaho/app/ml_service/.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8001
Restart=on-failure
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now trabaho-api        # and trabaho-ml if used
curl -s http://127.0.0.1:4000/api/health      # expect "status":"ok" and "connected":true
```

## 8. nginx and https

`/etc/nginx/sites-available/trabaho`:

```nginx
server {
    listen 80;
    server_name trabaho.example.gov.ph;
    root /var/www/trabaho;

    client_max_body_size 6m;          # uploads are capped at 5 MB by the API

    location /api/ {
        proxy_pass http://127.0.0.1:4000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location / {
        try_files $uri $uri/ /index.html;
    }

    # Always fetch the newest app shell after an update.
    location = /index.html { add_header Cache-Control "no-cache"; }
    location = /flutter_bootstrap.js { add_header Cache-Control "no-cache"; }
}
```

```bash
sudo ln -s /etc/nginx/sites-available/trabaho /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d trabaho.example.gov.ph      # obtains the certificate and adds the https server block
```

nginx must run on the **same machine** as the API: the API trusts forwarded client addresses from localhost only, and uses them for rate limiting and the audit log.

### Security headers

Add these to the https `server` block that certbot created. The API already sends its own security headers (helmet) for `/api/`.

```nginx
add_header Strict-Transport-Security "max-age=31536000" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
add_header Content-Security-Policy-Report-Only "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https://tile.openstreetmap.org; font-src 'self' data: https://fonts.gstatic.com; connect-src 'self' https://fonts.gstatic.com; worker-src 'self' blob:; object-src 'none'; base-uri 'self'; frame-ancestors 'none'" always;
```

The Content Security Policy is deliberately **report-only**. It has not been tested against the built app in a browser. Open every role's pages with the browser console open (map, file downloads, printable report, referral slip). Adjust the policy until no violations are reported, then rename the header to `Content-Security-Policy`. The printable report page has a small "Print" button that a strict policy may block; the browser's own Print (Ctrl+P) always works.

## 9. Before going live: data privacy (RA 10173)

These need decisions by the city, not by the system:

- [ ] **Data Protection Officer review** of the privacy notice. Registration currently shows version `2026-12-draft`. After approval, publish the final text and set **System settings → Privacy notice version**.
- [ ] **Paper consent form** for staff-assisted registration: a printed version of the approved notice that residents sign, and where barangay halls and PESO keep the signed forms. The system records only *how* consent was given.
- [ ] Registration of the processing system with the **National Privacy Commission**, if required for the city.
- [ ] A **retention period** for audit logs and closed records (the system keeps them indefinitely until a policy exists).
- [ ] Who may hold the **administrator** and **PESO** roles, and a written procedure for account erasure requests (administrators record a reason with each erasure).
- [ ] Confirm reference data: barangay names, and barangay centre points entered **only from an official source** (until then, the barangay overview says centre points are missing; it never guesses).
- [ ] Map tiles come from the OpenStreetMap Foundation's public tile servers, which allow light use under their [tile usage policy](https://operations.osmfoundation.org/policies/tiles/). If traffic grows, plan a tile provider or your own tile server (any paid service needs the city's approval).

## 10. Operating the system

### Backups

Back up **both** the database and the uploads folder. One without the other cannot be restored consistently.

```bash
# /etc/cron.d/trabaho-backup — nightly at 01:30
30 1 * * * trabaho pg_dump -Fc -d "postgres://trabaho_app:<password>@localhost/trabaho_ug_asenso" -f /var/backups/trabaho/db-$(date +\%F).dump && tar -czf /var/backups/trabaho/uploads-$(date +\%F).tgz -C /var/lib/trabaho uploads
```

- Keep copies **off the server** and encrypted. They contain personal data.
- Delete old copies on a schedule that matches the retention policy. Erased accounts remain in older backups until those expire.
- **Test a restore** at least once before go-live: `pg_restore -d <empty database> db-YYYY-MM-DD.dump`, then unpack the uploads archive into `UPLOAD_DIR`.

### Updating to a new version

```bash
sudo systemctl stop trabaho-api
# back up first (see above)
cd /opt/trabaho/app && sudo -u trabaho git pull           # or unpack the new release
cd backend && sudo -u trabaho npm ci --omit=dev
sudo -u trabaho npm run db:setup                           # applies new migrations only; applied ones are checksummed
sudo systemctl start trabaho-api
# rebuild the web app (section 6) and replace /var/www/trabaho/
```

Migrations are checksummed: if an already-applied migration file was changed, `db:setup` stops with an error instead of running it. Never edit an applied migration. New changes come as new numbered files.

### Monitoring and logs

- Health: `GET /api/health` returns database status and the number of applied migrations. Point your uptime monitor at it.
- Logs: `journalctl -u trabaho-api`. Logs are JSON. Passwords, tokens, cookies and `Authorization` headers are redacted, but logs still contain IP addresses and URLs. Keep them access-restricted and rotate them (journald defaults are fine).
- Every sign-in, approval, record view, export and account change is in the **Audit log** page (administrators).

### E-mail

Without SMTP the system works, but:

- password-reset e-mails are not sent;
- staff setup links are shown to the administrator to hand over instead;
- notification e-mail copies are skipped.

The API records the e-mail status honestly ("not configured"). After filling the `SMTP_*` settings and restarting the API, test it: request a password reset for your own account.

## 11. Windows Server notes

The system runs on Windows too (it was developed there):

- Install PostgreSQL with the EDB installer, and PostGIS via **Stack Builder → Spatial Extensions**.
- Run the API as a Windows service with a service wrapper approved by your IT office (for example NSSM), with the working directory `backend\` and the command `node src\server.js`.
- Use IIS with URL Rewrite + Application Request Routing, or nginx for Windows, for https and the `/api/` proxy, with the same rules as section 8. The reverse proxy must run on the same machine.
- In PowerShell, set one-off secrets with `$env:PGSUPERPASS='…'` and clear them with `Remove-Item Env:PGSUPERPASS`.

## 12. Security checklist

- [ ] `NODE_ENV=production`; the API starts without the "Unsafe production configuration" error.
- [ ] https only; port 4000, 5432 and 8001 not reachable from outside (firewall: allow 22, 80, 443 only).
- [ ] `.env` readable only by the service account; secrets not in git, chat or tickets.
- [ ] PostgreSQL accepts local connections only; the app role is not a superuser (`db:bootstrap` creates it that way).
- [ ] Uploads folder outside the web root and included in backups.
- [ ] Consider a virus scanner for uploads (e.g. ClamAV scanning the uploads folder). Uploads are type-checked from their bytes and always downloaded as attachments, but they are not scanned.
- [ ] Demo data not loaded (`SELECT count(*) FROM users WHERE data_origin = 'demo'` returns 0).
- [ ] At least two administrator accounts held by different people (the system refuses to remove the last active administrator).
- [ ] Content-Security-Policy tested and switched from report-only to enforced.
- [ ] Backups run, are copied off the server, and a restore has been tested.
- [ ] Operating system and packages receive security updates (`unattended-upgrades`).
