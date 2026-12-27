# waverobotics.com

Website of [Wave Robotics](https://waverobotics.com), FIRST Robotics team 2826.

Plone 6.2.4 backend + Volto 19.7.0 frontend. The project started from
[plone/2024.ploneconf.org](https://github.com/plone/2024.ploneconf.org) and keeps
its layout and some of its tooling.

Open work is listed in [TODO.md](TODO.md); changes are in
[CHANGELOG.md](CHANGELOG.md).

## Repository layout

- `backend/`: Plone, installed with pip and mxdev (no buildout). Policy package
  `ploneconf` in `backend/src/ploneconf`. Versions are pinned in
  `backend/constraints.txt` (the Plone release constraints plus add-ons).
- `frontend/`: Volto with volto-light-theme. The site's add-on is
  `frontend/packages/volto-ploneconf` (logo, header, footer, navigation, theme
  customizations). Its Header, Footer, Navigation, MobileNavigation and Tags
  replace the theme's through `config.settings.vlt.components` (see its
  `src/index.js`); there are no shadowed theme files. The image gallery
  listing uses the add-on's copy of Volto's template, which adds alternative
  text (`components/Blocks/Listing/ImageGallery.jsx`). Volto itself is checked
  out into `frontend/core` at the tag in `frontend/mrs.developer.json`;
  dependencies are locked in `frontend/pnpm-lock.yaml`.
- `devops/production/compose.yml`: the production stack.
- `devops/production/backup/`: the nightly content backup (script and systemd units).
- `devops/production/alerts/`: email alerts from the server (failed services, full disk).
- `devops/production/updates/`: alerts for the automatic OS updates (failed or stalled).
- `devops/backup-pull/`: daily copy of the server's backups to a Mac.
- `devops/perf/loadtime.js`: measures full page loads in a headless browser.
- `docs/slides/`: slides about the site for the team (Marp).
- `.github/workflows/`: checks and Docker image builds.

## Local development

Requirements: Python 3.10 to 3.13 (CI and the Docker image use 3.13), Node 22
(Volto 19 supports Node 22 and 24), pnpm 10.20.0 (via `corepack enable`), git.

### Backend

```shell
cd backend
make build
make start        # http://localhost:8080
```

If the checkout path contains spaces, the Makefile breaks. Use a path without
spaces (a symlink is fine) and pass it explicitly:

```shell
make build BACKEND_FOLDER=/path/without/spaces/backend
```

`make create-site` creates an empty site; for real content, start from a copy of
the production data (`instance/var/filestorage` and `instance/var/blobs`).

### Frontend

```shell
cd frontend
make install      # checks out Volto core, installs dependencies, builds @plone/registry
make start        # development server on http://localhost:3000
```

Production build, as the Docker image does it:

```shell
pnpm build
pnpm start:prod   # run from frontend/: the server must start in core/packages/volto
```

Set `RAZZLE_INTERNAL_API_PATH` (e.g. `http://localhost:8080/Plone`) and `PORT` to
point the frontend at another backend or port.

### Checks

These run in CI and must pass before images are built:

```shell
cd frontend && make lint && make ci-i18n && make test
```

The backend runs black, isort, flake8 and zpretty (via `plone/code-analysis-action`)
and `pytest tests`.

## Docker images

On every push that touches `backend/` or `frontend/`, GitHub Actions runs the
checks and pushes images to GHCR:

- `ghcr.io/tkimnguyen/waverobotics.com-backend`
- `ghcr.io/tkimnguyen/waverobotics.com-frontend`

Tags: `sha-<short commit>` for every build, the branch name, and `latest` for
`main`. Images are `linux/amd64`.

The root `docker-compose.yml` and the `stack-*` Makefile targets are the
upstream local stack (Traefik + Postgres) and are not used for production.

## Production

The server runs the two images with `devops/production/compose.yml`, behind nginx
on the host, which proxies to `127.0.0.1:3000` (frontend) and `127.0.0.1:8080`
(backend, `++api++`). The compose file sits in its own directory on the server
with an `.env` file that pins the image tag:

```shell
TAG=sha-abc1234
```

The backend container runs as the host user that owns the instance data. It mounts
the existing instance `var` directory as `/data` (database in `filestorage/`,
blobs in `blobs/`), so the data stays where it was before the move to containers.
Container logs go to Docker (`docker compose logs`), capped at 5 × 10 MB per
container (for the backend that is only a few days, and it is lost when the
container is recreated). The backend also writes its access log and event log
to `/data/log/instance-access.log` and `/data/log/instance.log` (the instance's
`var/log` on the host), configured in `backend/docker/zope.ini`; a host
logrotate rule keeps them for 4 weeks, compressed. That `zope.ini` is a copy of
the base image's with two file handlers added: compare it with the new base
image's (`docker run --rm --entrypoint cat plone/plone-backend:<version>
/app/etc/zope.ini`) when upgrading Plone.

### Deploying a new build

1. Wait for the GitHub Actions run to pass and note the `sha-...` tag.
2. On the server, in the compose directory: set `TAG` in `.env`, then

   ```shell
   docker compose pull
   docker compose up -d
   ```

3. Check the site. If something is wrong, set the previous tag and run the same
   two commands.
4. Each frontend image takes about 1.4 GB and the server disk is small: once the
   new build is fine, remove the older images (keep the previous one for a
   rollback), e.g. `docker image rm ghcr.io/tkimnguyen/waverobotics.com-frontend:sha-<old>`.
   GitHub keeps them, so `docker compose pull` can fetch one again.

CI builds a new image only for the side that changed (`backend/` or `frontend/`).
When only one side has a new tag, set `BACKEND_TAG` or `FRONTEND_TAG` in `.env`
instead of `TAG`; each overrides `TAG` for its own service.

### Upgrading Plone

A new Plone version usually needs a database migration, and the old version
cannot run on the migrated database. Plan a short maintenance window:

1. Pull the new images first (`docker compose pull`), with the site still up.
2. Try the migration on a copy of the data, using a separate compose project and
   port, with `devops/production/upgrade_site.py` (it runs
   the core and add-on upgrade steps for each site; usage is in the file):

   ```shell
   DATA_DIR=/path/to/copy BACKEND_PORT=8090 docker compose -p trial run --rm --no-deps \
       -v "$PWD/upgrade_site.py:/scripts/upgrade_site.py:ro" \
       backend run /scripts/upgrade_site.py </dev/null
   ```

3. In the window: `docker compose stop`, back up `filestorage/` and `blobs/`, run
   the same command on the real data (without `DATA_DIR`, `BACKEND_PORT` and
   `-p trial`), then `docker compose up -d`.
4. Rollback after a migration means restoring that backup and the previous tag.
   Changes made on the site after the migration are lost.

When scripting `docker compose run` over ssh, redirect stdin (`</dev/null`):
otherwise it consumes the rest of the script.

### Backups

`devops/production/backup/plone-backup.sh` backs up the site content every night
at 03:15 (server time), run by the systemd units next to it:

- the database: a full, compressed `repozo` backup of `Data.fs`, made with the
  current backend image in a throwaway container that mounts the data read-only;
- the blobs: an `rsync` copy per night, with unchanged files hard-linked to the
  previous night's copy, so each night only adds what changed.

It keeps 7 nights in `/home/plone/backups`, readable only by `plone` (the
backups include user accounts), and skips the run when less than 1 GB is free.

Install or update on the server, as root:

```shell
install -m 750 plone-backup.sh /usr/local/sbin/plone-backup.sh
install -m 644 plone-backup.service plone-backup.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now plone-backup.timer
```

Check: `cat /home/plone/backups/last-success`, `journalctl -u plone-backup`.
Restoring is described at the top of the script.

Alerts (needs the email setup below): if a backup fails, the drop-in in
`plone-backup.service.d/` emails the admin its status and last log lines. Every
day at 09:00, `plone-backup-check.sh` emails the admin if the last successful
backup is 30 hours old or more, which catches backups that stopped running.
Install them after the backup units:

```shell
install -m 755 plone-backup-check.sh /usr/local/sbin/plone-backup-check.sh
install -m 644 plone-backup-check.service plone-backup-check.timer /etc/systemd/system/
install -D -m 644 plone-backup.service.d/notify-failure.conf \
  /etc/systemd/system/plone-backup.service.d/notify-failure.conf
systemctl daemon-reload
systemctl enable --now plone-backup-check.timer
```

### Copy of the backups on a Mac

`devops/backup-pull/` copies the nightly backups (database backups and the
latest blob snapshot, about 750 MB) from the server to a Mac every morning.
The copies contain user accounts: keep them on an encrypted disk (FileVault).

- On the Mac, `pull-backups.sh` runs daily at 08:00 from the launchd agent
  `com.waverobotics.backup-pull` (at wake if the Mac was asleep). It writes one
  folder per day to `~/Backups/waverobotics/<date>/{filestorage,blobs}`, files
  unchanged since the day before hard-linked, keeps 7 days, and shows a macOS
  notification if a copy fails or the newest database backup is over 30 hours
  old. Log: `~/Library/Logs/waverobotics-backup-pull.log`.
- The Mac's SSH key is in `~plone/.ssh/authorized_keys` with
  `restrict,command="/usr/local/sbin/backup-pull-rrsync"`: it can only read
  `/home/plone/backups` with rsync (no shell, no writes). Pulls only work from
  addresses the Linode firewall allows for SSH.
- On the server, `backup-pull-check` (daily 09:10) emails the admin if no pull
  has connected in 72 hours.

Server, as root, from `devops/backup-pull/`:

```shell
install -m 755 backup-pull-rrsync backup-pull-check.sh /usr/local/sbin/
install -m 644 backup-pull-check.service backup-pull-check.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now backup-pull-check.timer
# then add the Mac's public key to ~plone/.ssh/authorized_keys (mode 600):
# restrict,command="/usr/local/sbin/backup-pull-rrsync" ssh-ed25519 AAAA... comment
```

Mac, from `devops/backup-pull/`:

```shell
ssh-keygen -t ed25519 -N "" -f ~/.ssh/waverobotics_backup_pull
mkdir -p ~/.local/bin ~/.config ~/Library/LaunchAgents
install -m 755 pull-backups.sh ~/.local/bin/waverobotics-pull-backups
echo 'HOST=plone@<server address>' > ~/.config/waverobotics-backup-pull.conf
sed "s|__HOME__|$HOME|g" com.waverobotics.backup-pull.plist \
  > ~/Library/LaunchAgents/com.waverobotics.backup-pull.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.waverobotics.backup-pull.plist
launchctl kickstart gui/$(id -u)/com.waverobotics.backup-pull  # first run now
```

To restore from the Mac copy, copy a day's `filestorage/` and `blobs/` back to
the server's `/home/plone/backups/` layout and follow the restore steps in
`plone-backup.sh`.

### Email alerts

The server sends mail through an outside SMTP account with `msmtp` (package
`msmtp-mta`, which provides `sendmail`); its settings and password are only on
the server (`/etc/msmtprc`, readable by root). Mail to `root` goes to the admin
through `/etc/aliases`. The scripts in `devops/production/alerts/`:

- `mail-admin`: `mail-admin "subject" < body` mails the address in
  `/etc/mail-admin.conf` (see `mail-admin.conf.example`).
- `notify-failure` and `notify-failure@.service`: a unit with
  `OnFailure=notify-failure@%n.service` emails the admin when it fails, with its
  status and last 40 log lines.
- `disk-alert` and `disk-alert.cron`: every day at 09:15, mail if a filesystem
  is over 85% full.

Install, as root, from `devops/production/alerts/`:

```shell
install -m 755 mail-admin notify-failure disk-alert /usr/local/sbin/
install -m 644 notify-failure@.service /etc/systemd/system/
install -m 644 disk-alert.cron /etc/cron.d/disk-alert
install -m 644 mail-admin.conf.example /etc/mail-admin.conf  # then set the address
systemctl daemon-reload
```

Test: `echo test | mail-admin "test from $(hostname)"`.

### OS updates

`unattended-upgrades` installs security updates every morning (06:00-07:00),
emails the admin a report when it installed something
(`Unattended-Upgrade::Mail`, `MailReport "on-change"`), and reboots at 04:30
when an update needs it. The files in `devops/production/updates/` add alerts
for when that stops working (needs the email setup above):

- `apt-daily.service.d/`: the daily package-list download gets a 1-hour time
  limit, so a stalled download can't block the daily jobs, and emails the
  admin if it fails.
- `apt-daily-upgrade.service.d/`: emails the admin if the install run fails.
  No time limit, so an install is never stopped halfway.
- `apt-updates-check.sh` with its service and timer: every day at 09:05,
  emails the admin if either job hasn't completed in 72 hours.

Install, as root, from `devops/production/updates/`:

```shell
install -D -m 644 apt-daily.service.d/waverobotics.conf \
  /etc/systemd/system/apt-daily.service.d/waverobotics.conf
install -D -m 644 apt-daily-upgrade.service.d/waverobotics.conf \
  /etc/systemd/system/apt-daily-upgrade.service.d/waverobotics.conf
install -m 755 apt-updates-check.sh /usr/local/sbin/apt-updates-check.sh
install -m 644 apt-updates-check.service apt-updates-check.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now apt-updates-check.timer
```

Test: `systemctl start apt-updates-check.service`, then
`journalctl -u apt-updates-check -n 5`.

### Site email

Plone's own email (password resets) is separate from the server's alert mail
above. It is all settings, none of it in this repo:

- Google Workspace SMTP relay (Admin console: Apps → Google Workspace → Gmail →
  Routing → SMTP relay service). It accepts mail from the server's IP address
  without a login, so no password is stored, and only for addresses in the
  domain.
- Plone mail control panel (`/controlpanel/mail`): server
  `smtp-relay.gmail.com`, port 587, no user name or password, sender
  `info@waverobotics.com` ("Wave Robotics").
- Volto Settings control panel (`/controlpanel/volto-settings`, Manager only):
  "Frontend domain" `https://waverobotics.com`. Reset links use it; the
  default, `http://localhost:3000`, gives broken links. A
  `VOLTO_FRONTEND_DOMAIN` environment variable on the backend would override
  it.
- DNS (Cloudflare): SPF includes `_spf.google.com`, DKIM key at
  `google._domainkey` (signing started in the Admin console under Gmail →
  Authenticate email), DMARC `v=DMARC1; p=none` at `_dmarc`.

Test: use "Forgot your password?" on the login page, and check the email's
headers for `spf=pass`, `dkim=pass header.d=waverobotics.com` and `dmarc=pass`.

### Page load times

`devops/perf/loadtime.js` loads pages in headless Chromium (Playwright), at
desktop size and as an iPhone 13, first with an empty cache and then as a
reload, and prints the median of several runs as a table: time to first byte,
first contentful paint, largest contentful paint, DOMContentLoaded, the load
event, the end of the last download (all in ms), the request count and the KB
transferred. It works for any site.

```shell
npm install playwright && npx playwright install chromium
node devops/perf/loadtime.js [--runs N] [--throttle] URL...
```

`--throttle` simulates a slow 4G connection (1.6 Mbit/s, 150 ms latency) and
a 4x slower CPU, like Lighthouse's mobile setting.

## Credits

Based on the [2024 Plone Conference site](https://github.com/plone/2024.ploneconf.org)
by the Plone Foundation and contributors, generated with
[cookiecutter-plone-starter](https://github.com/collective/cookiecutter-plone-starter).

## Slides

`docs/slides/waverobotics-site.md` is a short deck for the team: what the site
does for Wave Robotics, how it's built, and what changed in November 2026. It is
written for [Marp](https://marp.app); `waverobotics-site.html` next to it is the
rendered deck, published with GitHub Pages at
<https://tkimnguyen.github.io/waverobotics.com/slides/waverobotics-site.html>
(arrow keys move between slides, `f` goes full screen). Pages serves the
`docs/` folder of `main` as is; `docs/.nojekyll` stops GitHub from turning the
`.md` source into a page of the same name. It loads its images from `docs/slides/images/`, so keep the folder
together. To render it again after editing:

```shell
cd docs/slides
npx @marp-team/marp-cli@4.2.3 --no-stdin waverobotics-site.md -o waverobotics-site.html
```

Add `--pdf` or `--pptx` (and `--allow-local-files`) for other formats.
