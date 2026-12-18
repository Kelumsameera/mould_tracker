# Windows server (WSL2 + Docker Engine) and automatic deployment

The app runs on DESKTOP-SM5M2TO (Windows 11, LAN 192.168.0.130) at
https://tools.192.168.0.130.sslip.io:8444 (HTTP 8081 redirects there; see
[LOCAL-HTTPS.md](../LOCAL-HTTPS.md)), inside the WSL2 distro `Ubuntu-24.04`, with Docker
Engine (not Docker Desktop) and the root `compose.yaml`.

## Layout

| What | Where |
| --- | --- |
| App checkout (Git, detached at the deployed commit) | `/opt/tool-tracker/app` |
| Secrets (`MONGO_*`, `JWT_SECRET`, `APP_ORIGIN`, `NPM_REGISTRY`) | `/opt/tool-tracker/app/.env` (root only, not in Git) |
| Database backups before each deploy (last 14) | `/opt/tool-tracker/backups` |
| Deploy state and test logs | `/var/lib/tool-tracker-deploy` |
| Docker volumes | `tool-tracker_mongo-data`, `tool-tracker_mongo-config`, `tool-tracker_uploads` |

Never run `docker compose down -v`: it deletes the database and pictures.

## How a commit is deployed (no GitHub Actions, no paid service)

`tool-tracker-deploy.timer` runs `auto-deploy.sh` every minute:

1. `git ls-remote` checks `main` on GitHub. Nothing new: stop.
2. CI on the server: backend `npm test`, frontend `npm test` and `tsc --noEmit`, each in a throwaway
   `node:22` container. Failure: the commit is skipped (log in `/var/lib/tool-tracker-deploy/ci-<sha>.log`)
   until a newer commit is pushed.
3. Database backup, `git checkout <sha>`, `docker compose up -d --build` (this also runs `next build`).
4. Waits for `/api/health` to report the database connected. Unhealthy: goes back to the previous commit.

So: push to `main` → about 10 minutes later it is live.

```sh
journalctl -u tool-tracker-deploy.service -n 50     # deploy log
systemctl list-timers tool-tracker-deploy.timer      # next check
cat /var/lib/tool-tracker-deploy/deployed            # live commit
```

After changing `auto-deploy.sh` or the unit files, run `bash deploy/server/install.sh` again as root.

## Network notes

- `registry.npmjs.org` is blocked on this network; `.env` sets `NPM_REGISTRY=https://registry.yarnpkg.com`.
- Plain HTTP downloads are blocked; Ubuntu apt sources use HTTPS.
- WSL uses `networkingMode=mirrored` (`C:\Users\Admin\.wslconfig`), so the app listens on the PC's own IP.
  Port 8081 is allowed for the LAN in the Windows firewall and the Hyper-V firewall (rules `TT-App-8081`).
- Scheduled task "ToolTracker WSL keepalive" starts WSL at boot without a login, so Docker and the timer run.

## Remote access

OpenSSH Server on Windows, key login for `Admin`, firewall rule `TT-SSH-In` (LAN only):
`ssh Admin@192.168.0.130`, then `wsl -d Ubuntu-24.04 -u root` for the Linux side.
