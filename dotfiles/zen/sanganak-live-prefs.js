// Load the rice's live-theme AutoConfig script (sanganak-live.cfg, next to the
// zen binary). Installed by scripts/zen-live-hook.sh; the script itself says
// what it does. sandbox_enabled = false gives it chrome access, which it needs
// to recolour the workspaces; obscure_value 0 = plain-text file.
pref("general.config.filename", "sanganak-live.cfg");
pref("general.config.obscure_value", 0);
pref("general.config.sandbox_enabled", false);
