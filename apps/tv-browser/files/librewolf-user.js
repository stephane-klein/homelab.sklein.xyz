// Preferences for the TV browser profile.
//
// The TV has no local keyboard and the browser is the only application, so a
// closed last tab must not close the window: it leaves an empty tab instead.
user_pref("browser.tabs.closeWindowWithLastTab", false);

// After a crash, start with a blank page instead of the restore-session prompt.
user_pref("browser.sessionstore.resume_from_crash", false);
user_pref("browser.startup.homepage", "about:blank");
user_pref("browser.newtabpage.enabled", false);
