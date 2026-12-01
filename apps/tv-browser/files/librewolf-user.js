// Preferences for the TV browser profile.

// Keep the window open when the last tab closes: the TV has no local
// keyboard and the browser is the only application.
user_pref("browser.tabs.closeWindowWithLastTab", false);

// Restore the previous session at startup, and keep it after a crash.
user_pref("browser.startup.page", 3);
user_pref("browser.sessionstore.resume_from_crash", true);
user_pref("browser.startup.homepage", "about:blank");
user_pref("browser.newtabpage.enabled", false);

// Do not wipe cookies, site data and history on shutdown: logins and open
// tabs must survive.
user_pref("privacy.sanitize.sanitizeOnShutdown", false);

// DRM (Widevine) always on, without a per-site prompt.
user_pref("media.eme.enabled", true);
user_pref("media.eme.require-app-approval", false);
user_pref("media.gmp-widevinecdm.enabled", true);
user_pref("media.gmp-manager.updateEnabled", true);

// WebGL on.
user_pref("webgl.disabled", false);

// Standard tracking protection instead of LibreWolf's strict preset.
user_pref("browser.contentblocking.category", "standard");
user_pref("network.cookie.cookieBehavior", 4);
user_pref("privacy.resistFingerprinting", false);
