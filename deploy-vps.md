# Deploying Seekers of Christ QUIZ to a VPS

This guide puts the quiz on a subdomain of a domain you already own, served from an Ubuntu VPS that already runs [Caddy](https://caddyserver.com/) for another site. Players then open an ordinary `https://` address over Wi-Fi or mobile data, so they don't need to be on the same network as the host laptop. Use it as the backup when local Wi-Fi play ([local-run-app.md](local-run-app.md)) doesn't work, or as the main setup.

**Cost:** nothing extra. A subdomain of your own domain is free, Caddy gets a free Let's Encrypt certificate automatically, and the quiz needs only Node.js and about 15–50 MB of RAM next to the existing site.

## How it fits together

```
player's phone ──https──▶ Caddy (ports 80/443) ──▶ quiz app on 127.0.0.1:3100   (systemd service "quiz")
                               └──────────────────▶ your existing site           (untouched)
```

- The quiz runs as its own Linux user `quiz`, which has no password and cannot log in. It can read its code but write only to its data folder, so a bug in the quiz can't touch the other site or the system.
- It listens only on `127.0.0.1:3100`, which is reachable from inside the VPS only. Visitors always go through Caddy, which handles HTTPS. No new firewall port is opened.
- Quizzes are stored in `/srv/quiz/data/quizzes.json`. There is no database. The VPS has its own quiz library, separate from your laptop's.

| | Existing site | Quiz |
|---|---|---|
| Address | `example.org` | `quiz.example.org` |
| Folder | its own | `/srv/quiz` |
| Runs as | its own services | systemd service `quiz`, user `quiz` |
| Admin login | its own accounts | `ADMIN_PASSWORD` in `/etc/quiz.env` |

## Placeholders

Replace these everywhere below:

| Placeholder | Meaning |
|---|---|
| `<user>@<vps-ip>` | Your SSH login on the VPS, e.g. the user you normally deploy with |
| `<vps-ip>` | The VPS's public IPv4 address |
| `quiz.example.org` | The subdomain for the quiz |

Commands are marked **[LAPTOP]** (a terminal on your computer, in this repository) or **[VPS]** (a terminal logged in with `ssh <user>@<vps-ip>`). Keep one terminal logged in to the VPS and open another for laptop commands.

> **Tip:** pasting long multi-line blocks into an SSH terminal can garble them (lines overwrite each other). This guide copies files with `scp` instead of pasting them. Run the remaining commands one at a time.

---

## 1. Check SSH access

**[LAPTOP]**

```bash
ssh <user>@<vps-ip>
```

The prompt should change to something like `<user>@vps:~$`. That user needs `sudo`.

## 2. Point the subdomain at the VPS

At the DNS provider that hosts your domain's nameservers, add one record:

| Type | Name / Host | Value | TTL |
|---|---|---|---|
| `A` | `quiz` | `<vps-ip>` | default |

Leave every other record alone. Then check it:

**[LAPTOP]**

```bash
dig +short NS example.org                        # which nameservers host the domain
dig @<one-of-those-nameservers> +short quiz.example.org
dig @1.1.1.1 +short quiz.example.org
```

Both answers should be `<vps-ip>`. The panel can take a few minutes to an hour to publish a new record to its nameservers. Keep going with steps 3–7 meanwhile; only step 8 needs DNS.

**Avoid looking the name up before the record exists.** Resolvers remember a "does not exist" answer for as long as the domain's SOA record says, often up to 24 hours. If the nameserver already answers correctly but `1.1.1.1` or `8.8.8.8` still returns nothing, clear their cache for that name at [Cloudflare's purge page](https://one.one.one.one/purge-cache/) and [Google's flush page](https://developers.google.com/speed/public-dns/cache).

## 3. Install Node.js 22

**[VPS]**

```bash
node --version
```

If it prints `v22.x` or newer, skip this step. Otherwise install Node 22 from NodeSource. Ubuntu's own `nodejs` package (`sudo apt install nodejs`) is too old for this app.

```bash
curl -fsSL https://deb.nodesource.com/setup_22.x -o /tmp/nodesource_setup.sh
sudo bash /tmp/nodesource_setup.sh
sudo apt install -y nodejs
node --version
which node        # should be /usr/bin/node
```

The app has no npm dependencies, so there is no `npm install` step and nothing for `npm audit` to check.

## 4. Create the `quiz` user and folders

**[VPS]**

```bash
sudo useradd --system --no-create-home --home-dir /srv/quiz --shell /usr/sbin/nologin quiz
sudo mkdir -p /srv/quiz/app /srv/quiz/data
sudo chown root:root /srv/quiz/app
sudo chown quiz:quiz /srv/quiz/data
sudo chmod 750 /srv/quiz/data
ls -la /srv/quiz
```

Expected:

```
drwxr-xr-x root root ... app
drwxr-x--- quiz quiz ... data
```

`app` belongs to root, so the quiz can read its code but not change it. `data` is the only folder it can write to.

## 5. Upload the code

`git archive` packs only committed files, so `data/`, `data-demo/` and any stray local files stay behind. Commit (or at least check out) the version you want to deploy first.

**[LAPTOP]**

```bash
git archive --format=tar.gz -o /tmp/quiz.tar.gz HEAD
scp /tmp/quiz.tar.gz <user>@<vps-ip>:/tmp/
```

**[VPS]**

```bash
sudo tar -xzf /tmp/quiz.tar.gz -C /srv/quiz/app
sudo chown -R root:root /srv/quiz/app
rm /tmp/quiz.tar.gz
ls /srv/quiz/app
```

You should see `lib`, `public`, `server.js`, `package.json` and so on.

## 6. Create the settings file

Choose an admin password: at least 16 characters, using letters, digits, `-` or `_` only. Spaces, quotes, `\` and `$` can be misread by systemd. To generate one:

**[VPS]**

```bash
openssl rand -base64 24 | tr -d '/+=' | cut -c1-20
```

Store it in your password manager. You'll use it to sign in to **My quizzes**.

Write the file with an editor rather than pasting a command, so the password doesn't end up in your shell history:

```bash
sudo nano /etc/quiz.env
```

```
ADMIN_PASSWORD=your-password-here
HOST=127.0.0.1
PORT=3100
COOKIE_SECURE=true
DATA_DIR=/srv/quiz/data
```

Save with `Ctrl+O`, `Enter`, then exit with `Ctrl+X`. Lock the file so only root can read it:

```bash
sudo chown root:root /etc/quiz.env
sudo chmod 600 /etc/quiz.env
```

| Setting | Why |
|---|---|
| `HOST=127.0.0.1` | Reachable only from inside the VPS; the public goes through Caddy |
| `PORT=3100` | Any free port works; Caddy points at it in step 8. Check it's free with `ss -ltn \| grep 3100` |
| `COOKIE_SECURE=true` | The admin login cookie is sent over HTTPS only |
| `DATA_DIR` | Where `quizzes.json` lives |

## 7. Install the systemd service

The service file is [`deploy/quiz.service`](deploy/quiz.service) in this repository. It runs `node server.js` as `quiz`, restarts it if it crashes, starts it at boot, allows writes only to `/srv/quiz/data`, and caps its memory at 400 MB so it can't starve the other site.

**[LAPTOP]**

```bash
scp deploy/quiz.service <user>@<vps-ip>:/tmp/
```

**[VPS]**

```bash
sudo mv /tmp/quiz.service /etc/systemd/system/quiz.service
sudo chown root:root /etc/systemd/system/quiz.service
sudo chmod 644 /etc/systemd/system/quiz.service
sudo systemctl daemon-reload
sudo systemctl enable --now quiz
sudo systemctl status quiz --no-pager
ss -ltn | grep 3100
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3100/
```

Expected:

- `status` shows **`active (running)`**. The log line "ready at http://localhost:3100" is normal; it's the internal address. If the log says **Temporary admin password**, the service didn't read `ADMIN_PASSWORD`, so check `/etc/quiz.env`.
- `ss` shows `127.0.0.1:3100`, **not** `0.0.0.0:3100`.
- `curl` prints `200`.

## 8. Connect the subdomain in Caddy

The Caddy block is short:

```caddyfile
quiz.example.org {
	header -Server
	reverse_proxy 127.0.0.1:3100
}
```

The app sends its own security headers (CSP and others), and Caddy passes live updates (server-sent events) through without buffering. Don't add `encode` here: compressing the event stream can delay live updates.

Write it to a file on the laptop, replacing the domain, then upload it:

**[LAPTOP]**

```bash
printf '\nquiz.example.org {\n\theader -Server\n\treverse_proxy 127.0.0.1:3100\n}\n' > /tmp/quiz.caddy
cat /tmp/quiz.caddy
scp /tmp/quiz.caddy <user>@<vps-ip>:/tmp/
```

The Caddyfile is shared with the other site, so a mistake here affects both. Back it up and validate before reloading.

**[VPS]**

```bash
sudo cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak-$(date +%F)
sudo sh -c 'cat /tmp/quiz.caddy >> /etc/caddy/Caddyfile'
rm /tmp/quiz.caddy
sudo caddy validate --config /etc/caddy/Caddyfile
```

**Continue only if it ends with `Valid configuration`.** A warning about formatting is harmless. If validation fails, restore the backup and look at the error:

```bash
sudo cp /etc/caddy/Caddyfile.bak-$(date +%F) /etc/caddy/Caddyfile
```

When it's valid, reload Caddy. A reload doesn't disconnect visitors of the other site.

```bash
sudo systemctl reload caddy
sleep 15
curl -sI https://quiz.example.org/ | head -3                                  # expect HTTP/2 200
curl -s -o /dev/null -w 'other site: %{http_code}\n' https://example.org/      # the existing site still works
```

The first HTTPS request can fail for up to a minute while Caddy obtains the certificate. If it keeps failing, check DNS (step 2) and:

```bash
sudo journalctl -u caddy -n 30 --no-pager | grep -i quiz
```

## 9. Test from a phone

1. Turn off the phone's Wi-Fi so it uses mobile data.
2. Open `https://quiz.example.org`.
3. On the laptop, open the same address, click **My quizzes** and sign in with the password from `/etc/quiz.env`.
4. **Host live** the starter quiz, join from the phone (and any other devices) with the PIN, and play through to the final results.

Then load the real questions, for example with **Import Excel** in the quiz editor, well before the event.

---

## Day-to-day operations

All on **[VPS]**.

| Task | Command |
|---|---|
| Is it running? | `sudo systemctl status quiz --no-pager` |
| Live logs | `sudo journalctl -u quiz -f` |
| Restart | `sudo systemctl restart quiz` |
| Stop / start | `sudo systemctl stop quiz` / `sudo systemctl start quiz` |
| Change the admin password | `sudo nano /etc/quiz.env`, then restart |

**A restart, update or VPS reboot ends every live game and signs the admin out. Saved quizzes are kept.** Never restart during an event.

### Update the app to a newer version

Unpack into a fresh folder and swap it in, so files deleted from the repository don't linger and the previous version stays available for rollback.

**[LAPTOP]**

```bash
git archive --format=tar.gz -o /tmp/quiz.tar.gz HEAD
scp /tmp/quiz.tar.gz <user>@<vps-ip>:/tmp/
```

**[VPS]**

```bash
sudo rm -rf /srv/quiz/app.new && sudo mkdir /srv/quiz/app.new
sudo tar -xzf /tmp/quiz.tar.gz -C /srv/quiz/app.new
sudo chown -R root:root /srv/quiz/app.new
rm /tmp/quiz.tar.gz
sudo rm -rf /srv/quiz/app.old
sudo mv /srv/quiz/app /srv/quiz/app.old
sudo mv /srv/quiz/app.new /srv/quiz/app
sudo systemctl restart quiz
sudo systemctl status quiz --no-pager
```

If [`deploy/quiz.service`](deploy/quiz.service) changed, copy it again as in step 7 and run `sudo systemctl daemon-reload` before the restart.

**Roll back** to the previous version:

```bash
sudo rm -rf /srv/quiz/app.bad && sudo mv /srv/quiz/app /srv/quiz/app.bad
sudo mv /srv/quiz/app.old /srv/quiz/app
sudo systemctl restart quiz
```

### Back up the quiz library

Only `quiz` and root can read the data folder, so copy the file out first.

**[VPS]**

```bash
sudo cp /srv/quiz/data/quizzes.json /tmp/quizzes-backup.json
sudo chown $USER /tmp/quizzes-backup.json
```

**[LAPTOP]**

```bash
scp <user>@<vps-ip>:/tmp/quizzes-backup.json quizzes-backup-$(date +%F).json
ssh <user>@<vps-ip> rm /tmp/quizzes-backup.json
```

To restore one, upload it to `/tmp/` on the VPS, then:

```bash
sudo systemctl stop quiz
sudo cp /tmp/quizzes.json /srv/quiz/data/quizzes.json
sudo chown quiz:quiz /srv/quiz/data/quizzes.json
sudo systemctl start quiz
```

Stop the service first: it keeps the library in memory and would overwrite the file on the next save.

### Security updates for Node.js

Ubuntu's automatic security updates cover Ubuntu's own packages only, not Node.js from NodeSource. Update it with the VPS's regular maintenance, outside events:

```bash
sudo apt update && sudo apt upgrade -y
sudo systemctl restart quiz
```

The app keeps using the old Node.js until it restarts. **Node.js 22 stops receiving security fixes at the end of April 2027.** Before then, move the laptop and the VPS to Node.js 24 by repeating step 3 with `setup_24.x`, test, and restart the service.

### Remove the quiz from the VPS

```bash
sudo systemctl disable --now quiz
sudo rm /etc/systemd/system/quiz.service /etc/quiz.env
sudo systemctl daemon-reload
sudo rm -rf /srv/quiz            # deletes the quiz library too; back it up first
sudo userdel quiz
```

Then delete the `quiz.example.org { … }` block from `/etc/caddy/Caddyfile`, validate, reload Caddy, and remove the DNS record.

---

## Notes

- **Players need internet.** Each phone needs mobile data or any working Wi-Fi, and so does the host laptop. Keep the local Wi-Fi setup ([local-run-app.md](local-run-app.md)) as a further fallback in case the venue has poor signal.
- **Join and login limits are shared.** Behind Caddy every request reaches the app from `127.0.0.1`, so the per-address limits apply to all players together: 300 joins and 10 admin sign-in attempts per minute. That's enough for a room of up to 200 players.

## Troubleshooting

| Problem | Check |
|---|---|
| `quiz.example.org` doesn't resolve | Step 2: the record at the nameserver, then the resolver cache |
| Certificate or HTTPS error | DNS must point at the VPS before Caddy can get a certificate; `sudo journalctl -u caddy -n 50 --no-pager` |
| `502 Bad Gateway` | The quiz service isn't running: `sudo systemctl status quiz`, `sudo journalctl -u quiz -n 50 --no-pager` |
| Service fails right after start | `sudo journalctl -u quiz -n 50 --no-pager`. Common causes: `/usr/bin/node` missing or too old, a typo in `/etc/quiz.env`, port 3100 already in use |
| Admin password not accepted | Wrong value in `/etc/quiz.env`, or the service wasn't restarted after changing it |
| Startup log shows **Temporary admin password** | `ADMIN_PASSWORD` is missing from `/etc/quiz.env` |
| Saving a quiz fails, or quizzes are missing after a restart | `DATA_DIR` must be `/srv/quiz/data`, and that folder must belong to `quiz`. The service may write nowhere else |
