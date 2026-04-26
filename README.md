# SSH-Monitor 🔐

An automatic Bash installer that sets up **SMS and Email alerts** for every successful SSH login on a Debian 13 server, deployed as a native systemd service.

## ✨ Features

- **SMS Notifications** : Instant alert via the Free Mobile API on every SSH login
- **HTML Email** : Elegant email template with full session details (user, hostname, FQDN, source IP, server IP, SSH port, geolocation, date & time)
- **Toggle notifications** : Enable or disable SMS and Email independently via simple variables
- **Auto-detection** : Hostname, domain and FQDN are detected automatically if not set
- **Duplicate prevention** : Same user/IP pair is ignored within a 5-second window
- **systemd service** : Runs at boot, auto-restarts on failure, integrated with journald
- **Log rotation** : Weekly rotation, 12-week retention, compressed
- **Single-run setup** : One script configures everything — no manual steps required
- **No external dependencies** : Uses only `curl`, `msmtp` and `bash`

## 🚀 Installation

### Prerequisites

- Debian 13 (Trixie) or later
- OpenSSH server installed and running
- A Free Mobile account with the **SMS Notifications** option enabled
- An available SMTP relay (local Postfix, Gmail, custom relay, etc.)
- Root access

### Quick install

1. **Download the installer**

```bash
wget https://raw.githubusercontent.com/o2Cloud-fr/SSH-Monitor/main/install-ssh-monitor.sh
```

2. **Edit the configuration variables** at the top of the file

```bash
nano install-ssh-monitor.sh
```

3. **Run as root — once**

```bash
chmod +x install-ssh-monitor.sh
sudo bash install-ssh-monitor.sh
```

That's it. The script installs dependencies, configures msmtp, deploys the monitoring daemon, registers the systemd service and optionally sends a test notification.

## ⚙️ Configuration

All variables are located at the top of `install-ssh-monitor.sh`. After installation they are stored in `/opt/ssh-monitor/config.env` and can be changed at any time without re-running the installer.

### Notification toggles

```bash
ENABLE_SMS="yes"    # yes = enable SMS alerts,   no = disable
ENABLE_EMAIL="yes"  # yes = enable email alerts, no = disable
```

At least one must be set to `yes`. If both are disabled the installer exits with an error.

### Free Mobile API

Enable SMS notifications in your **Free Mobile Customer Space**:
> My Account → My Options → SMS Notifications → Enable

```bash
FREE_USER="12345678"          # Your Free Mobile ID (8 digits)
FREE_PASS="XXXXXXXXXXXXXXXX"  # API key generated automatically by Free Mobile
```

### SMTP Email

```bash
SMTP_HOST="smtp.example.com"
SMTP_PORT="587"
SMTP_USER="alerts@example.com"
SMTP_PASS="your_smtp_password"
SMTP_FROM="alerts@example.com"
SMTP_FROM_NAME="SSH Monitor"
SMTP_TO="admin@example.com"
SMTP_TLS="ssl"   # yes = STARTTLS (587)  |  ssl = SSL/TLS (465)  |  no = plain
```

| Scenario | SMTP_HOST | SMTP_PORT | SMTP_TLS |
|---|---|---|---|
| Local Postfix | `localhost` | `25` | `no` |
| Gmail | `smtp.gmail.com` | `587` | `yes` |
| Custom relay | `smtp.example.com` | `587` | `yes` |
| SSL direct | `smtp.example.com` | `465` | `ssl` |

### Server identity

```bash
SERVER_HOSTNAME=""   # e.g. my-server   (empty = auto-detected)
SERVER_DOMAIN=""     # e.g. example.com (empty = auto-detected)
SERVER_FQDN=""       # e.g. my-server.example.com (empty = auto-detected)
```

### Email branding

```bash
BRAND_NAME="o2Cloud SSH Monitor"
BRAND_SUBTITLE="INFRASTRUCTURE & SECURITY"
BRAND_COLOR="#e63946"   # Primary color (header, brand name)
BRAND_ACCENT="#2196F3"  # Accent color (links, highlighted values)
```

## 📧 Notification previews

### Free Mobile SMS

```
[SSH] Successful login
Server: my-server.example.com
User: alice
Client IP: 82.64.12.5
Server LAN IP: 192.168.1.1
Server WAN IP: 203.0.113.10
Date: 24/04/2026 at 14:35:12
```

### HTML Email

The email uses a clean light design with:
- Branded header with your `BRAND_NAME` and a green **SSH CONNECTION** badge
- Lock icon 🔐 and session summary
- Monospace details table: user, hostname, FQDN, client IP, server LAN IP, server WAN IP, SSH port, geolocation, date & time, timezone
- Auto-generated footer with server name and admin email

## 🔧 Management

### Change settings after installation

```bash
nano /opt/ssh-monitor/config.env
systemctl restart ssh-monitor
```

### Service control

```bash
systemctl status  ssh-monitor    # Check service status
systemctl restart ssh-monitor    # Restart after config change
systemctl stop    ssh-monitor    # Stop the monitor
systemctl disable ssh-monitor    # Disable at boot
```

### Logs

```bash
# Real-time service log (journald)
journalctl -u ssh-monitor -f

# Persistent log file
tail -f /var/log/ssh-monitor.log
```

Log entry format:
```
2026-04-24 14:35:12 SSH login - User: alice | Client IP: 82.64.12.5 | Server LAN: 192.168.1.1 | Server WAN: 203.0.113.10 | PID: 4821
2026-04-24 14:35:12 SMS sent successfully (HTTP 200)
2026-04-24 14:35:13 Email sent to admin@example.com (subject: [SSH] Successful login - alice@my-server (82.64.12.5))
```

### Manual notification test

```bash
# Re-run only the test step by sourcing config and calling the FreeMobile API directly
source /opt/ssh-monitor/config.env
curl "https://smsapi.free-mobile.fr/sendmsg?user=${FREE_USER}&pass=${FREE_PASS}&msg=SSH+Monitor+Test"
```

## 📁 Installed files

| Path | Description |
|---|---|
| `/opt/ssh-monitor/config.env` | Runtime configuration (chmod 600) |
| `/opt/ssh-monitor/ssh-monitor.sh` | Monitoring daemon (chmod 750) |
| `/opt/ssh-monitor/email-template.html` | HTML email template |
| `/etc/systemd/system/ssh-monitor.service` | systemd unit file |
| `/etc/msmtprc` | msmtp SMTP client config (chmod 600) |
| `/var/log/ssh-monitor.log` | Persistent log file |
| `/etc/logrotate.d/ssh-monitor` | Log rotation config |

## 🔍 Troubleshooting

### Service not starting

```bash
# Check systemd status and last 20 log lines
systemctl status ssh-monitor
journalctl -u ssh-monitor -n 20
```

### No SSH events detected

```bash
# Confirm your SSH daemon name (ssh vs sshd)
systemctl list-units | grep -i ssh

# Watch journald manually
journalctl -u ssh.service -u sshd.service -f
```

### SMS not received

- Ensure the option is enabled in your Free Mobile Customer Space
- Test the API URL directly in a browser:
  `https://smsapi.free-mobile.fr/sendmsg?user=XXXX&pass=XXXX&msg=test`
- Check the log: `cat /var/log/ssh-monitor.log`

### Email not received

```bash
# Verify msmtp config
msmtp --serverinfo --host="${SMTP_HOST}" --port="${SMTP_PORT}"

# Check msmtp log
tail -f /var/log/msmtp.log

# Check system mail log
tail -f /var/log/mail.log
```

### Duplicate notifications

The daemon ignores the same user+IP pair within a 5-second window using temporary files in `/tmp/ssh-monitor-last-*`. If duplicates still occur, verify that journald is not replaying old entries on restart.

## 🛠️ Technical details

### Architecture

- **Language** : Bash 5+ (no external interpreters required at runtime)
- **Trigger** : `journalctl -f` watching `ssh.service` / `sshd.service` in real time
- **SMS** : HTTPS GET to `smsapi.free-mobile.fr` via `curl`
- **Email** : `msmtp` lightweight SMTP client — no Postfix required
- **Geolocation** : `ip-api.com` free JSON endpoint (3-second timeout, graceful fallback)
- **Deduplication** : Timestamp files under `/tmp`
- **Log** : Flat file + syslog via `logger`

### Detection pattern

The daemon matches lines from journald containing:

```
Accepted (publickey|password|keyboard-interactive) for
```

This covers all standard OpenSSH authentication methods.

### systemd hardening

The service unit applies the following restrictions:

```ini
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=full
ReadWritePaths=/opt/ssh-monitor /var/log /tmp
```

## ⚠️ Security notes

- `/opt/ssh-monitor/config.env` and `/etc/msmtprc` are chmod **600** (root only) — they contain your API key and SMTP password
- Never commit these files or the installer with real credentials to a public repository
- The monitoring daemon runs as **root** via systemd — review the script before deploying on production systems
- Geolocation calls are made to a third-party API (`ip-api.com`) — disable `get_geo()` in the daemon if this is a concern

## 🤝 Contributing

1. Fork the project
2. Create a feature branch (`git checkout -b feature/my-feature`)
3. Commit your changes (`git commit -m 'Add my feature'`)
4. Push to the branch (`git push origin feature/my-feature`)
5. Open a Pull Request

## 📄 License

This project is licensed under the MIT License. See the `LICENSE` file for details.

## 👤 Author

**o2Cloud**
- GitHub: [@o2Cloud-fr](https://github.com/o2Cloud-fr)
- Email: github@o2cloud.fr

## 🔗 Badges

[![Bash](https://img.shields.io/badge/Bash-5%2B-4EAA25?style=for-the-badge&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Debian](https://img.shields.io/badge/Debian-13-A81D33?style=for-the-badge&logo=debian&logoColor=white)](https://www.debian.org/)
[![OpenSSH](https://img.shields.io/badge/OpenSSH-monitored-0078D4?style=for-the-badge&logo=openssh&logoColor=white)](https://www.openssh.com/)
[![Free Mobile](https://img.shields.io/badge/Free_Mobile-SMS_API-CD1426?style=for-the-badge)](https://mobile.free.fr/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=for-the-badge)](LICENSE)

---

⭐ **If this project helps you, feel free to give it a star!**

> **Note**: The monitoring daemon runs with root privileges via systemd. Always protect your configuration files and never share your Free Mobile API key or SMTP credentials publicly.
