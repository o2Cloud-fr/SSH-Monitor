#!/bin/bash
# ============================================================
#  SSH Monitor - Installation & Configuration
#  Monitor successful SSH connections
#  SMS via FreeMobile API + Email via SMTP
#  Compatible: Debian 13
#  Config  -> nano /opt/ssh-monitor/config.env
#  Service -> systemctl restart ssh-monitor
# ============================================================

set -euo pipefail

# ============================================================
#  CONFIGURATION - EDIT THESE VARIABLES BEFORE RUNNING
# ============================================================

# --- Activation des notifications ---
ENABLE_SMS="yes"               # yes = activer les alertes SMS,   no = désactiver
ENABLE_EMAIL="yes"             # yes = activer les alertes email,  no = désactiver

# --- FreeMobile SMS ---
FREE_USER="123456789"           # Votre identifiant FreeMobile (numéro)
FREE_PASS=""   # Clé API FreeMobile (espace abonné > Mon compte > Mes options)

# --- SMTP Email ---
SMTP_HOST="smtp.gmail.com"
SMTP_PORT="465"
SMTP_USER="exemple@gmail.com"
SMTP_PASS=""
SMTP_FROM="exemple@gmail.com"
SMTP_FROM_NAME="SSH Monitor"
SMTP_TO="exemple@gmail.com"
SMTP_TLS="ssl"                 # yes = STARTTLS (port 587), ssl = SSL/TLS (port 465), no = plain

# --- Server identity (leave empty for auto-detection) ---
SERVER_HOSTNAME=""             # e.g. my-server  (empty = auto)
SERVER_DOMAIN=""               # e.g. example.com  (empty = auto)
SERVER_FQDN=""                 # e.g. my-server.example.com (empty = auto)

# --- Email branding ---
BRAND_NAME="SSH Monitor"
BRAND_SUBTITLE="INFRASTRUCTURE & SECURITY"
BRAND_COLOR="#e63946"          # Primary brand color (red by default)
BRAND_ACCENT="#2196F3"         # Accent color (blue)
BRAND_ADMIN_EMAIL="${SMTP_TO}" # Displayed in email footer

# ============================================================
#  DO NOT EDIT BELOW THIS LINE
# ============================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

INSTALL_DIR="/opt/ssh-monitor"
SCRIPT_PATH="${INSTALL_DIR}/ssh-monitor.sh"
SERVICE_PATH="/etc/systemd/system/ssh-monitor.service"
CONFIG_PATH="${INSTALL_DIR}/config.env"
LOG_PATH="/var/log/ssh-monitor.log"
EMAIL_TEMPLATE_PATH="${INSTALL_DIR}/email-template.html"

log_info()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*"; }
log_step()    { echo -e "\n${BLUE}${BOLD}▶ $*${NC}"; }
log_success() { echo -e "${GREEN}${BOLD}✓ $*${NC}"; }

# ============================================================
banner() {
cat << 'EOF'
 _____ ______ _   _   __  __             _ _
/ _____/ ____| | | | |  \/  |           (_) |
| (___| (___ | |_| | | \  / | ___  _ __ _| |_ ___  _ __
 \___ \\___ \|  _  | | |\/| |/ _ \| '_ \| | __/ _ \| '__|
 ____) |___) | | | | | |  | | (_) | | | | | || (_) | |
|_____/_____/|_| |_| |_|  |_|\___/|_| |_|_|\__\___/|_|

  SSH Connection Monitor -> FreeMobile SMS + SMTP Email
  Debian 13 - Automatic installation
EOF
echo ""
}

# Ensure the script is run as root
check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        log_error "Use: sudo bash $0"
        exit 1
    fi
}

# Validate required configuration variables before proceeding
check_config() {
    log_step "Validating configuration"
    local errors=0

    # At least one notification channel must be enabled
    if [[ "$ENABLE_SMS" != "yes" && "$ENABLE_EMAIL" != "yes" ]]; then
        log_error "Both ENABLE_SMS and ENABLE_EMAIL are disabled. Enable at least one."
        ((errors++))
    fi

    # Validate SMS credentials only if SMS is enabled
    if [[ "$ENABLE_SMS" == "yes" ]]; then
        [[ "$FREE_USER" == "12345678" ]] && { log_warn "FREE_USER not configured (required because ENABLE_SMS=yes)"; ((errors++)); }
        [[ "$FREE_PASS" == "xxxxxxxxxxxxxxxx" ]] && { log_warn "FREE_PASS not configured (required because ENABLE_SMS=yes)"; ((errors++)); }
    else
        log_info "SMS disabled (ENABLE_SMS=no)"
    fi

    # Validate SMTP credentials only if email is enabled
    if [[ "$ENABLE_EMAIL" == "yes" ]]; then
        [[ "$SMTP_HOST" == "smtp.example.com" ]] && { log_warn "SMTP_HOST not configured (required because ENABLE_EMAIL=yes)"; ((errors++)); }
        [[ "$SMTP_PASS" == "your_smtp_password" ]] && { log_warn "SMTP_PASS not configured (required because ENABLE_EMAIL=yes)"; ((errors++)); }
    else
        log_info "Email disabled (ENABLE_EMAIL=no)"
    fi

    if [[ $errors -gt 0 ]]; then
        log_error "$errors variable(s) not configured. Edit the script and re-run."
        exit 1
    fi
    log_success "Configuration validated (SMS=${ENABLE_SMS}, Email=${ENABLE_EMAIL})"
}

# Auto-detect server hostname, domain and FQDN if not set manually
detect_server_info() {
    log_step "Detecting server information"

    if [[ -z "$SERVER_HOSTNAME" ]]; then
        SERVER_HOSTNAME=$(hostname -s 2>/dev/null || hostname)
    fi
    if [[ -z "$SERVER_DOMAIN" ]]; then
        SERVER_DOMAIN=$(hostname -d 2>/dev/null || dnsdomainname 2>/dev/null || echo "local")
        [[ -z "$SERVER_DOMAIN" || "$SERVER_DOMAIN" == "(none)" ]] && SERVER_DOMAIN="local"
    fi
    if [[ -z "$SERVER_FQDN" ]]; then
        SERVER_FQDN=$(hostname -f 2>/dev/null || echo "${SERVER_HOSTNAME}.${SERVER_DOMAIN}")
    fi

    log_info "Hostname : ${SERVER_HOSTNAME}"
    log_info "Domain   : ${SERVER_DOMAIN}"
    log_info "FQDN     : ${SERVER_FQDN}"
}

# Install required packages if missing (curl, msmtp, logger)
install_dependencies() {
    log_step "Installing dependencies"

    apt-get update -qq
    local pkgs=()

    command -v curl    &>/dev/null || pkgs+=(curl)
    command -v msmtp   &>/dev/null || pkgs+=(msmtp msmtp-mta)
    command -v logger  &>/dev/null || pkgs+=(bsdutils)

    if [[ ${#pkgs[@]} -gt 0 ]]; then
        log_info "Installing: ${pkgs[*]}"
        apt-get install -y -qq "${pkgs[@]}"
        log_success "Packages installed"
    else
        log_success "All dependencies are already installed"
    fi
}

# Write /etc/msmtprc with the provided SMTP settings
configure_msmtp() {
    log_step "Configuring msmtp (SMTP client)"

    local tls_config=""
    if [[ "$SMTP_TLS" == "yes" ]]; then
        tls_config="tls on
tls_starttls on"
    elif [[ "$SMTP_TLS" == "ssl" ]]; then
        tls_config="tls on
tls_starttls off"
    else
        tls_config="tls off"
    fi

    # Write config line by line to avoid heredoc expansion issues with special chars in password
    {
        echo "# msmtp configuration - SSH Monitor"
        echo "defaults"
        echo "auth           on"
        echo "${tls_config}"
        echo "tls_trust_file /etc/ssl/certs/ca-certificates.crt"
        echo "logfile        /var/log/msmtp.log"
        echo ""
        echo "account        default"
        echo "host           ${SMTP_HOST}"
        echo "port           ${SMTP_PORT}"
        echo "from           ${SMTP_FROM}"
        echo "user           ${SMTP_USER}"
        printf 'password %s\n' "${SMTP_PASS}"
    } > /etc/msmtprc

    chmod 600 /etc/msmtprc
    log_success "msmtp configured"
}

# Create the installation directory
create_install_dir() {
    log_step "Creating installation directory"
    mkdir -p "${INSTALL_DIR}"
    log_success "Directory created: ${INSTALL_DIR}"
}

# Write the runtime config.env file sourced by the monitor script
create_config() {
    log_step "Writing configuration file"

    # Write config using printf to safely handle special characters in passwords
    {
        echo "# SSH Monitor - Runtime Configuration"
        echo "# Generated on $(date '+%Y-%m-%d at %H:%M:%S')"
        echo ""
        echo "ENABLE_SMS=\"${ENABLE_SMS}\""
        echo "ENABLE_EMAIL=\"${ENABLE_EMAIL}\""
        echo ""
        printf 'FREE_USER="%s"\n' "${FREE_USER}"
        printf 'FREE_PASS="%s"\n' "${FREE_PASS}"
        echo ""
        printf 'SMTP_FROM="%s"\n' "${SMTP_FROM}"
        printf 'SMTP_FROM_NAME="%s"\n' "${SMTP_FROM_NAME}"
        printf 'SMTP_TO="%s"\n' "${SMTP_TO}"
        echo ""
        echo "SERVER_HOSTNAME=\"${SERVER_HOSTNAME}\""
        echo "SERVER_DOMAIN=\"${SERVER_DOMAIN}\""
        echo "SERVER_FQDN=\"${SERVER_FQDN}\""
        echo ""
        printf 'BRAND_NAME="%s"\n' "${BRAND_NAME}"
        printf 'BRAND_SUBTITLE="%s"\n' "${BRAND_SUBTITLE}"
        echo "BRAND_COLOR=\"${BRAND_COLOR}\""
        echo "BRAND_ACCENT=\"${BRAND_ACCENT}\""
        printf 'BRAND_ADMIN_EMAIL="%s"\n' "${BRAND_ADMIN_EMAIL}"
        echo ""
        echo "LOG_PATH=\"${LOG_PATH}\""
        echo "EMAIL_TEMPLATE_PATH=\"${EMAIL_TEMPLATE_PATH}\""
    } > "${CONFIG_PATH}"

    chmod 600 "${CONFIG_PATH}"
    log_success "Configuration saved: ${CONFIG_PATH}"
}

# Generate the HTML email template with placeholder tokens
create_email_template() {
    log_step "Creating HTML email template"

    cat > "${EMAIL_TEMPLATE_PATH}" << 'HTMLEOF'
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml" lang="en">
<head>
  <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="x-apple-disable-message-reformatting" />
  <title>New SSH Event</title>
  <!--[if mso]>
  <noscript>
    <xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml>
  </noscript>
  <![endif]-->
  <style type="text/css">
    body, table, td { -webkit-text-size-adjust: 100%; -ms-text-size-adjust: 100%; }
    table, td { mso-table-lspace: 0pt; mso-table-rspace: 0pt; }
    img { -ms-interpolation-mode: bicubic; border: 0; outline: none; text-decoration: none; }
    body { margin: 0 !important; padding: 0 !important; background-color: #f0f2f7; }
    a { color: ACCENT_COLOR_PLACEHOLDER; }
  </style>
</head>
<body style="margin:0;padding:0;background-color:#f0f2f7;font-family:Arial,Helvetica,sans-serif;">

<!-- Outer wrapper -->
<table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%" style="background-color:#f0f2f7;">
  <tr>
    <td align="center" style="padding:30px 15px;">

      <!-- Email card: max 580px -->
      <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="580" style="max-width:580px;width:100%;">

        <!-- ===== HEADER ===== -->
        <tr>
          <td style="background-color:#ffffff;border-radius:10px 10px 0 0;border-bottom:2px solid #f0f2f7;padding:0;">
            <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%">
              <tr>
                <!-- Brand -->
                <td style="padding:18px 24px;" valign="middle">
                  <span style="font-size:20px;font-weight:700;color:BRAND_COLOR_PLACEHOLDER;font-family:Arial,Helvetica,sans-serif;letter-spacing:-0.5px;">BRAND_NAME_PLACEHOLDER</span><br />
                  <span style="font-size:9px;font-weight:600;color:#8892a4;letter-spacing:1.5px;text-transform:uppercase;font-family:Arial,Helvetica,sans-serif;">BRAND_SUBTITLE_PLACEHOLDER</span>
                </td>
                <!-- Badge -->
                <td align="right" style="padding:18px 24px;" valign="middle">
                  <span style="display:inline-block;background-color:#e8f5e9;color:#2e7d32;font-size:11px;font-weight:700;padding:6px 14px;border-radius:20px;font-family:Arial,Helvetica,sans-serif;letter-spacing:0.5px;">&#9679;&nbsp;SSH CONNECTION</span>
                </td>
              </tr>
            </table>
          </td>
        </tr>

        <!-- ===== BODY ===== -->
        <tr>
          <td style="background-color:#ffffff;padding:28px 24px 24px 24px;">

            <!-- Icon -->
            <table role="presentation" border="0" cellpadding="0" cellspacing="0">
              <tr>
                <td style="background-color:#fff9e6;border:2px solid #ffe082;border-radius:12px;width:56px;height:56px;text-align:center;vertical-align:middle;font-size:26px;padding:0 12px;">
                  &#128274;
                </td>
              </tr>
            </table>

            <!-- Title -->
            <p style="margin:16px 0 4px 0;font-size:24px;font-weight:700;color:#1a1f2e;font-family:Arial,Helvetica,sans-serif;letter-spacing:-0.5px;">New SSH Event</p>
            <p style="margin:0 0 6px 0;font-size:14px;color:#6b7280;font-family:Arial,Helvetica,sans-serif;">
              User <strong style="color:ACCENT_COLOR_PLACEHOLDER;">SSH_USER_PLACEHOLDER</strong> has connected via SSH
            </p>

            <!-- Status box -->
            <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%" style="margin:10px 0 24px 0;">
              <tr>
                <td style="background-color:#f0fdf4;border:1px solid #bbf7d0;border-radius:6px;padding:10px 14px;">
                  <span style="font-family:'Courier New',Courier,monospace;font-size:12px;color:#2e7d32;line-height:1.6;">
                    SSH session is active. The connection is secured and encrypted.
                  </span>
                </td>
              </tr>
            </table>

            <!-- Section label -->
            <p style="margin:0 0 8px 0;font-size:9px;font-weight:700;letter-spacing:2px;text-transform:uppercase;color:#9ca3af;font-family:Arial,Helvetica,sans-serif;">Session Details</p>

            <!-- Details table -->
            <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%" style="border:1px solid #e8eaf0;border-radius:8px;border-collapse:separate;overflow:hidden;">

              <!-- Row: User -->
              <tr style="background-color:#ffffff;">
                <td width="36" style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;" valign="middle">&#128100;</td>
                <td width="120" style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">User</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;font-weight:700;color:ACCENT_COLOR_PLACEHOLDER;border-bottom:1px solid #f3f4f6;" valign="middle">SSH_USER_PLACEHOLDER</td>
              </tr>

              <!-- Row: Hostname -->
              <tr style="background-color:#fafbfc;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#128187;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">Hostname</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">HOSTNAME_PLACEHOLDER</td>
              </tr>

              <!-- Row: FQDN -->
              <tr style="background-color:#ffffff;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#127758;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">FQDN</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">FQDN_PLACEHOLDER</td>
              </tr>

              <!-- Row: Client IP (source of the SSH connection) -->
              <tr style="background-color:#fafbfc;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#128268;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">Client IP</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">IP_SOURCE_PLACEHOLDER</td>
              </tr>

              <!-- Row: Server LAN IP -->
              <tr style="background-color:#ffffff;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#128421;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">Server LAN IP</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">IP_SERVER_PLACEHOLDER</td>
              </tr>

              <!-- Row: Server WAN IP -->
              <tr style="background-color:#fafbfc;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#127760;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">Server WAN IP</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">IP_WAN_PLACEHOLDER</td>
              </tr>

              <!-- Row: SSH Port -->
              <tr style="background-color:#ffffff;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#128273;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">SSH Port</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">SSH_PORT_PLACEHOLDER</td>
              </tr>

              <!-- Row: Geolocation -->
              <tr style="background-color:#fafbfc;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;border-bottom:1px solid #f3f4f6;" valign="middle">&#127757;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;border-bottom:1px solid #f3f4f6;" valign="middle">Geolocation</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;border-bottom:1px solid #f3f4f6;" valign="middle">GEO_PLACEHOLDER</td>
              </tr>

              <!-- Row: Date & Time (no bottom border = last row) -->
              <tr style="background-color:#ffffff;">
                <td style="padding:10px 10px 10px 14px;font-size:16px;text-align:center;" valign="middle">&#128336;</td>
                <td style="padding:10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#6b7280;" valign="middle">Date &amp; Time</td>
                <td style="padding:10px 14px 10px 8px;font-family:'Courier New',Courier,monospace;font-size:12px;color:#1a1f2e;" valign="middle">DATETIME_PLACEHOLDER</td>
              </tr>

            </table>
          </td>
        </tr>

        <!-- ===== FOOTER ===== -->
        <tr>
          <td style="background-color:#f8f9fc;border-top:1px solid #e8eaf0;border-radius:0 0 10px 10px;padding:0;">
            <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%">
              <tr>
                <td style="padding:14px 24px;" valign="middle">
                  <span style="font-size:10px;color:#9ca3af;font-family:Arial,Helvetica,sans-serif;line-height:1.6;">
                    This message was automatically generated by the SSH monitoring system<br />
                    Server: <strong style="color:#6b7280;">HOSTNAME_PLACEHOLDER</strong> &bull; Timezone: <strong style="color:#6b7280;">TIMEZONE_PLACEHOLDER</strong>
                  </span>
                </td>
                <td align="right" style="padding:14px 24px;" valign="middle">
                  <span style="font-size:13px;font-weight:700;color:BRAND_COLOR_PLACEHOLDER;font-family:Arial,Helvetica,sans-serif;">BRAND_NAME_PLACEHOLDER</span>
                </td>
              </tr>
            </table>
          </td>
        </tr>

        <!-- ===== BOTTOM BAR ===== -->
        <tr>
          <td align="center" style="padding:12px 0 0 0;">
            <span style="font-size:10px;color:#9ca3af;letter-spacing:1px;text-transform:uppercase;font-family:Arial,Helvetica,sans-serif;">
              BRAND_NAME_PLACEHOLDER &middot; MONITORING SYSTEM &middot;
              <a href="mailto:ADMIN_EMAIL_PLACEHOLDER" style="color:#9ca3af;text-decoration:none;">ADMIN_EMAIL_PLACEHOLDER</a>
            </span>
          </td>
        </tr>

      </table>
    </td>
  </tr>
</table>

</body>
</html>
HTMLEOF

    log_success "HTML email template created"
}

# Write the runtime monitoring script deployed to INSTALL_DIR
create_monitor_script() {
    log_step "Creating SSH monitoring script"

    cat > "${SCRIPT_PATH}" << 'SCRIPTEOF'
#!/bin/bash
# SSH Monitor - Connection detection and notification daemon
# Launched automatically via the systemd service

# ---- Load runtime configuration ----
CONFIG_PATH="/opt/ssh-monitor/config.env"
if [[ ! -f "$CONFIG_PATH" ]]; then
    echo "ERROR: Configuration file not found: $CONFIG_PATH" >&2
    exit 1
fi
source "$CONFIG_PATH"

EMAIL_TEMPLATE_PATH="/opt/ssh-monitor/email-template.html"

# ---- Utility functions ----

# Append a timestamped entry to the log file and to syslog
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "${LOG_PATH}"
    logger -t "ssh-monitor" "$*"
}

# Retrieve the primary LAN IP address of the server
get_server_ip() {
    ip route get 1.1.1.1 2>/dev/null | grep -oP 'src \K[\d.]+' | head -1 \
        || hostname -I 2>/dev/null | awk '{print $1}' \
        || echo "unknown"
}

# Retrieve the public WAN IP of the server (3 s timeout, two fallback endpoints)
get_wan_ip() {
    curl -s --max-time 3 "https://api.ipify.org" 2>/dev/null \
        || curl -s --max-time 3 "https://ifconfig.me/ip" 2>/dev/null \
        || echo "Unavailable"
}

# Geolocate a public IP address using the ip-api.com free endpoint (3 s timeout)
get_geo() {
    local ip="$1"
    local info
    info=$(curl -s --max-time 3 "http://ip-api.com/json/${ip}?fields=country,regionName,city,org" 2>/dev/null)
    if [[ -n "$info" ]]; then
        local city country region org
        city=$(echo "$info"    | grep -oP '"city"\s*:\s*"\K[^"]+')
        region=$(echo "$info"  | grep -oP '"regionName"\s*:\s*"\K[^"]+')
        country=$(echo "$info" | grep -oP '"country"\s*:\s*"\K[^"]+')
        org=$(echo "$info"     | grep -oP '"org"\s*:\s*"\K[^"]+')
        echo "${city}, ${region}, ${country} (${org})"
    else
        echo "Unavailable"
    fi
}

# Detect the listening SSH port from the active socket list
get_ssh_port() {
    ss -tlnp 2>/dev/null | grep sshd | awk '{print $4}' | grep -oP ':\K\d+' | head -1 || echo "22"
}

# Return the configured system timezone
get_timezone() {
    timedatectl show --property=Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo "UTC"
}

# Escape special sed characters in a replacement value (& / \)
sed_escape() {
    printf '%s' "$1" | sed 's/[&/\]/\\&/g'
}

# ---- FreeMobile SMS sender ----
send_sms() {
    local message="$1"
    # URL-encode the message via Python 3 urllib
    local encoded_msg
    encoded_msg=$(python3 -c "import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))" "$message" 2>/dev/null \
        || echo "$message" | sed 's/ /+/g; s/[éè]/e/g; s/[àâ]/a/g')

    local url="https://smsapi.free-mobile.fr/sendmsg?user=${FREE_USER}&pass=${FREE_PASS}&msg=${encoded_msg}"
    local response
    response=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$url" 2>/dev/null)

    if [[ "$response" == "200" ]]; then
        log "SMS sent successfully (HTTP $response)"
    else
        log "ERROR: SMS delivery failed (HTTP $response)"
    fi
}

# ---- HTML email sender via msmtp ----
send_email() {
    local subject="$1"
    local html_body="$2"
    local timestamp
    timestamp=$(date '+%a, %d %b %Y %H:%M:%S %z')

    local email_content
    email_content="From: ${SMTP_FROM_NAME} <${SMTP_FROM}>
To: ${SMTP_TO}
Subject: ${subject}
Date: ${timestamp}
MIME-Version: 1.0
Content-Type: text/html; charset=UTF-8

${html_body}"

    echo "$email_content" | msmtp --read-envelope-from -t 2>>"${LOG_PATH}"
    local exit_code=$?
    if [[ $exit_code -eq 0 ]]; then
        log "Email sent to ${SMTP_TO} (subject: ${subject})"
    else
        log "ERROR: Email delivery failed (code: ${exit_code})"
    fi
}

# ---- Process a single successful SSH login event ----
process_ssh_event() {
    local ssh_user="$1"
    local ip_source="$2"
    local pid="$3"

    local datetime
    datetime=$(date '+%d/%m/%Y at %H:%M:%S')
    local ip_server
    ip_server=$(get_server_ip)
    local ip_wan
    ip_wan=$(get_wan_ip)
    local ssh_port
    ssh_port=$(get_ssh_port)
    local timezone
    timezone=$(get_timezone)
    local geo
    geo=$(get_geo "$ip_source")

    log "SSH login - User: ${ssh_user} | Client IP: ${ip_source} | Server LAN: ${ip_server} | Server WAN: ${ip_wan} | PID: ${pid}"

    # ---- SMS notification ----
    if [[ "${ENABLE_SMS}" == "yes" ]]; then
        local sms_msg="[SSH] Successful login
Server: ${SERVER_FQDN}
User: ${ssh_user}
Client IP: ${ip_source}
Server LAN IP: ${ip_server}
Server WAN IP: ${ip_wan}
Date: ${datetime}"
        send_sms "$sms_msg"
    else
        log "SMS disabled, notification skipped"
    fi

    # ---- HTML email notification ----
    if [[ "${ENABLE_EMAIL}" == "yes" ]]; then
        if [[ ! -f "$EMAIL_TEMPLATE_PATH" ]]; then
            log "ERROR: Email template not found: $EMAIL_TEMPLATE_PATH"
            return 1
        fi

        local html_body
        html_body=$(cat "$EMAIL_TEMPLATE_PATH")

        # Escape all values before sed substitution (handles & / \ in values like BRAND_SUBTITLE)
        html_body=$(echo "$html_body" | sed "s|BRAND_NAME_PLACEHOLDER|$(sed_escape "${BRAND_NAME}")|g")
        html_body=$(echo "$html_body" | sed "s|BRAND_SUBTITLE_PLACEHOLDER|$(sed_escape "${BRAND_SUBTITLE}")|g")
        html_body=$(echo "$html_body" | sed "s|BRAND_COLOR_PLACEHOLDER|$(sed_escape "${BRAND_COLOR}")|g")
        html_body=$(echo "$html_body" | sed "s|ACCENT_COLOR_PLACEHOLDER|$(sed_escape "${BRAND_ACCENT}")|g")
        html_body=$(echo "$html_body" | sed "s|ADMIN_EMAIL_PLACEHOLDER|$(sed_escape "${BRAND_ADMIN_EMAIL}")|g")
        html_body=$(echo "$html_body" | sed "s|SSH_USER_PLACEHOLDER|$(sed_escape "${ssh_user}")|g")
        html_body=$(echo "$html_body" | sed "s|HOSTNAME_PLACEHOLDER|$(sed_escape "${SERVER_HOSTNAME}")|g")
        html_body=$(echo "$html_body" | sed "s|FQDN_PLACEHOLDER|$(sed_escape "${SERVER_FQDN}")|g")
        html_body=$(echo "$html_body" | sed "s|IP_SOURCE_PLACEHOLDER|$(sed_escape "${ip_source}")|g")
        html_body=$(echo "$html_body" | sed "s|IP_SERVER_PLACEHOLDER|$(sed_escape "${ip_server}")|g")
        html_body=$(echo "$html_body" | sed "s|IP_WAN_PLACEHOLDER|$(sed_escape "${ip_wan}")|g")
        html_body=$(echo "$html_body" | sed "s|SSH_PORT_PLACEHOLDER|$(sed_escape "${ssh_port}")|g")
        html_body=$(echo "$html_body" | sed "s|GEO_PLACEHOLDER|$(sed_escape "${geo}")|g")
        html_body=$(echo "$html_body" | sed "s|DATETIME_PLACEHOLDER|$(sed_escape "${datetime}")|g")
        html_body=$(echo "$html_body" | sed "s|TIMEZONE_PLACEHOLDER|$(sed_escape "${timezone}")|g")

        local subject="[SSH] Successful login - ${ssh_user}@${SERVER_HOSTNAME} (${ip_source})"
        send_email "$subject" "$html_body"
    else
        log "Email disabled, notification skipped"
    fi
}

# ---- Main loop: tail journald for successful SSH authentications ----
main() {
    log "SSH Monitor started (PID $$)"
    log "Watching: ${SERVER_FQDN}"

    # Auto-detect the active SSH systemd unit (ssh.service or sshd.service)
    local ssh_units=()
    systemctl is-active --quiet ssh.service  2>/dev/null && ssh_units+=("-u" "ssh.service")
    systemctl is-active --quiet sshd.service 2>/dev/null && ssh_units+=("-u" "sshd.service")
    if [[ ${#ssh_units[@]} -eq 0 ]]; then
        ssh_units=("-u" "ssh.service" "-u" "sshd.service")
        log "WARNING: No active SSH unit detected, watching both ssh.service and sshd.service"
    fi
    log "Monitoring units: ${ssh_units[*]}"

    # Follow journald in real time; set +e so the pipe does not kill the daemon
    set +e
    journalctl "${ssh_units[@]}" -f -n 0 --output=short 2>/dev/null | \
    while IFS= read -r line; do
        # Match accepted authentications (public key, password, keyboard-interactive)
        if echo "$line" | grep -qiE "Accepted (publickey|password|keyboard-interactive) for"; then
            local ssh_user ip_source pid
            ssh_user=$(echo "$line" | grep -oP 'for \K\S+')
            ip_source=$(echo "$line" | grep -oP 'from \K[\d.a-fA-F:]+')
            pid=$(echo "$line" | grep -oP 'sshd\[\K\d+')

            # Deduplicate: ignore the same user+IP pair within a 5-second window
            local event_key="${ssh_user}_${ip_source}"
            local last_event_file="/tmp/ssh-monitor-last-${event_key//\//_}"
            local now
            now=$(date +%s)

            if [[ -f "$last_event_file" ]]; then
                local last_time
                last_time=$(cat "$last_event_file")
                if (( now - last_time < 5 )); then
                    continue
                fi
            fi
            echo "$now" > "$last_event_file"

            process_ssh_event "$ssh_user" "$ip_source" "$pid"
        fi
    done
    set -e

    # journalctl exited unexpectedly — systemd Restart=on-failure will relaunch
    log "ERROR: journalctl pipe exited. systemd will restart the service."
    exit 1
}

main
SCRIPTEOF

    chmod 750 "${SCRIPT_PATH}"
    log_success "Monitoring script created: ${SCRIPT_PATH}"
}

# Write the systemd unit file
create_service() {
    log_step "Creating systemd service"

    cat > "${SERVICE_PATH}" << EOF
[Unit]
Description=SSH Monitor - Successful SSH connection alerting
Documentation=man:sshd(8)
After=network.target ssh.service sshd.service
Wants=ssh.service

[Service]
Type=simple
ExecStart=${SCRIPT_PATH}
Restart=on-failure
RestartSec=10s
StandardOutput=journal
StandardError=journal
SyslogIdentifier=ssh-monitor

# Hardening
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=full
ReadWritePaths=${INSTALL_DIR} /var/log /tmp

[Install]
WantedBy=multi-user.target
EOF

    log_success "Service file created: ${SERVICE_PATH}"
}

# Enable and start the systemd service
enable_start_service() {
    log_step "Enabling and starting the service"

    systemctl daemon-reload
    systemctl enable ssh-monitor.service
    systemctl start  ssh-monitor.service

    sleep 3
    if systemctl is-active --quiet ssh-monitor.service; then
        log_success "ssh-monitor service is active and running"
    else
        log_error "Service did not start. Automatic diagnostics:"
        echo ""
        journalctl -u ssh-monitor.service -n 20 --no-pager 2>/dev/null || true
        echo ""
        log_error "Manual fix: journalctl -u ssh-monitor -n 50"
    fi
}

# Create log file with proper permissions and configure weekly log rotation
setup_log() {
    log_step "Configuring log file"
    touch "${LOG_PATH}"
    chmod 640 "${LOG_PATH}"
    chown root:adm "${LOG_PATH}" 2>/dev/null || chown root:root "${LOG_PATH}"

    # Weekly rotation, kept for 12 weeks, compressed
    cat > /etc/logrotate.d/ssh-monitor << 'EOF'
/var/log/ssh-monitor.log {
    weekly
    rotate 12
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
}
EOF
    log_success "Log configured: ${LOG_PATH}"
}

# Optionally send a test SMS and/or email to validate the configuration
test_notifications() {
    log_step "Notification test (optional)"
    echo ""
    read -rp "  Do you want to test the enabled notifications now? [y/N] " test_choice

    if [[ "$test_choice" =~ ^[yYoO]$ ]]; then
        source "${CONFIG_PATH}"

        # ---- SMS test ----
        if [[ "${ENABLE_SMS}" == "yes" ]]; then
            log_info "Sending test SMS..."
            local test_msg="[SSH-MONITOR TEST] Setup successful on ${SERVER_FQDN} - $(date '+%Y-%m-%d %H:%M')"
            local encoded
            encoded=$(python3 -c "import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))" "$test_msg" 2>/dev/null || echo "$test_msg")
            local sms_url="https://smsapi.free-mobile.fr/sendmsg?user=${FREE_USER}&pass=${FREE_PASS}&msg=${encoded}"
            local sms_code
            sms_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$sms_url")
            if [[ "$sms_code" == "200" ]]; then
                log_success "Test SMS sent (HTTP 200)"
            else
                log_warn "Test SMS failed (HTTP $sms_code). Check FREE_USER and FREE_PASS."
            fi
        else
            log_info "SMS test skipped (ENABLE_SMS=no)"
        fi

        # ---- Email test ----
        if [[ "${ENABLE_EMAIL}" == "yes" ]]; then
            log_info "Sending test email..."
            local test_html
            test_html=$(cat "${EMAIL_TEMPLATE_PATH}")

            # Escape helper for sed replacements (handles & / \ in values)
            _esc() { printf '%s' "$1" | sed 's/[&/\]/\\&/g'; }

            local test_ip_wan
            test_ip_wan=$(curl -s --max-time 3 "https://api.ipify.org" 2>/dev/null || echo "Unavailable")

            test_html=$(echo "$test_html" | sed "s|BRAND_NAME_PLACEHOLDER|$(_esc "${BRAND_NAME}")|g")
            test_html=$(echo "$test_html" | sed "s|BRAND_SUBTITLE_PLACEHOLDER|$(_esc "${BRAND_SUBTITLE}")|g")
            test_html=$(echo "$test_html" | sed "s|BRAND_COLOR_PLACEHOLDER|$(_esc "${BRAND_COLOR}")|g")
            test_html=$(echo "$test_html" | sed "s|ACCENT_COLOR_PLACEHOLDER|$(_esc "${BRAND_ACCENT}")|g")
            test_html=$(echo "$test_html" | sed "s|ADMIN_EMAIL_PLACEHOLDER|$(_esc "${BRAND_ADMIN_EMAIL}")|g")
            test_html=$(echo "$test_html" | sed "s|SSH_USER_PLACEHOLDER|testuser|g")
            test_html=$(echo "$test_html" | sed "s|HOSTNAME_PLACEHOLDER|$(_esc "${SERVER_HOSTNAME}")|g")
            test_html=$(echo "$test_html" | sed "s|FQDN_PLACEHOLDER|$(_esc "${SERVER_FQDN}")|g")
            test_html=$(echo "$test_html" | sed "s|IP_SOURCE_PLACEHOLDER|1.2.3.4|g")
            test_html=$(echo "$test_html" | sed "s|IP_SERVER_PLACEHOLDER|$(hostname -I | awk '{print $1}')|g")
            test_html=$(echo "$test_html" | sed "s|IP_WAN_PLACEHOLDER|$(_esc "${test_ip_wan}")|g")
            test_html=$(echo "$test_html" | sed "s|SSH_PORT_PLACEHOLDER|22|g")
            test_html=$(echo "$test_html" | sed "s|GEO_PLACEHOLDER|Paris, Ile-de-France, France (Test ISP)|g")
            test_html=$(echo "$test_html" | sed "s|DATETIME_PLACEHOLDER|$(date '+%d/%m/%Y at %H:%M:%S')|g")
            test_html=$(echo "$test_html" | sed "s|TIMEZONE_PLACEHOLDER|$(timedatectl show --property=Timezone --value 2>/dev/null || echo 'UTC')|g")

            local ts
            ts=$(date '+%a, %d %b %Y %H:%M:%S %z')
            local email="From: ${SMTP_FROM_NAME} <${SMTP_FROM}>
To: ${SMTP_TO}
Subject: [SSH-MONITOR TEST] Setup email - ${SERVER_FQDN}
Date: ${ts}
MIME-Version: 1.0
Content-Type: text/html; charset=UTF-8

${test_html}"

            if echo "$email" | msmtp --read-envelope-from -t 2>/dev/null; then
                log_success "Test email sent to ${SMTP_TO}"
            else
                log_warn "Test email failed. Check SMTP settings in /etc/msmtprc"
            fi
        else
            log_info "Email test skipped (ENABLE_EMAIL=no)"
        fi
    else
        log_info "Test skipped."
    fi
}

# Display a post-install summary with service status and key file locations
print_summary() {
    local sms_status email_status
    [[ "$ENABLE_SMS"   == "yes" ]] && sms_status="${GREEN}enabled${NC}"   || sms_status="${YELLOW}disabled${NC}"
    [[ "$ENABLE_EMAIL" == "yes" ]] && email_status="${GREEN}enabled${NC}" || email_status="${YELLOW}disabled${NC}"

    echo ""
    echo -e "${GREEN}${BOLD}╔══════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}${BOLD}║         INSTALLATION COMPLETED SUCCESSFULLY          ║${NC}"
    echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "  ${CYAN}Monitored server :${NC} ${SERVER_FQDN}"
    echo -e "  ${CYAN}SMS alerts       :${NC} $(echo -e $sms_status)  ->  ${FREE_USER}"
    echo -e "  ${CYAN}Email alerts     :${NC} $(echo -e $email_status)  ->  ${SMTP_TO}"
    echo ""
    echo -e "  ${YELLOW}To change SMS/Email settings after installation:${NC}"
    echo -e "    nano ${INSTALL_DIR}/config.env"
    echo -e "    systemctl restart ssh-monitor"
    echo ""
    echo -e "  ${YELLOW}Useful commands:${NC}"
    echo -e "    systemctl status ssh-monitor"
    echo -e "    journalctl -u ssh-monitor -f"
    echo -e "    tail -f ${LOG_PATH}"
    echo ""
    echo -e "  ${YELLOW}Installed files:${NC}"
    echo -e "    ${INSTALL_DIR}/config.env          (runtime configuration)"
    echo -e "    ${INSTALL_DIR}/ssh-monitor.sh      (monitoring daemon)"
    echo -e "    ${INSTALL_DIR}/email-template.html (HTML email template)"
    echo -e "    ${SERVICE_PATH}"
    echo -e "    /etc/msmtprc                       (SMTP client config)"
    echo -e "    ${LOG_PATH}"
    echo ""
}

# ============================================================
#  MAIN ENTRY POINT
# ============================================================
banner
check_root
check_config
detect_server_info
install_dependencies
configure_msmtp
create_install_dir
create_config
create_email_template
create_monitor_script
create_service
setup_log
enable_start_service
test_notifications
print_summary