-- Prosody configuration for the homelab XMPP service.
-- Managed by the apps/prosody Helm chart.

-- The administrator JID comes from the prosody-accounts Secret created by the
-- deploy script. Account names are kept in Gopass, not in this repository.
admins = { ENV_XMPP_ADMIN_JID }

-- Registration is disabled. Accounts are created by the deploy script with
-- prosodyctl, using credentials stored in Gopass.
allow_registration = false

modules_enabled = {
    -- Core XMPP modules
    "disco";
    "roster";
    "saslauth";
    "tls";

    -- Conversations and multi-client support
    "blocklist";
    "bookmarks";
    "carbons";
    "csi_simple";
    "smacks";
    "mam";
    "pep";
    "private";
    "vcard4";
    "vcard_legacy";
    "cloud_notify";

    -- Operations and diagnostics
    "limits";
    "ping";
    "time";
    "uptime";
    "version";
    "account_activity";
    "admin_adhoc";
}

authentication = "internal_hashed"

-- Store accounts, rosters and the message archive in SQLite on the PVC.
storage = "sql"
sql = {
    driver = "SQLite3";
    database = "prosody.sqlite";
}

-- Keep MAM history; the volume is small for a few accounts.
default_archive_policy = true
archive_expires_after = "never"

-- Only direct TLS is exposed. Public clients connect on port 443 through
-- Traefik, which forwards raw TLS to port 5223 inside the pod.
c2s_ports = {}
c2s_direct_tls_ports = { 5223 }

-- No inbound federation listener. Outbound s2s stays available for
-- mod_cloud_notify and the Conversations push service.
s2s_ports = {}
s2s_direct_tls_ports = {}

c2s_require_encryption = true
s2s_require_encryption = true
s2s_secure_auth = true

log = {
    info = "*console";
}

VirtualHost "xmpp.stephane-klein.info"
ssl = {
    certificate = "/etc/prosody/certs/tls.crt";
    key = "/etc/prosody/certs/tls.key";
}
