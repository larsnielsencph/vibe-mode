#!/bin/sh
# Install with sudo as the intended user, or via the app's Power settings.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 077
[ "$(id -u)" = 0 ] || { echo "Administrator approval required." >&2; exit 1; }
uid="${1:-${SUDO_UID:-}}"
case "$uid" in ''|*[!0-9]*|0) echo "Missing user ID" >&2; exit 1 ;; esac
id "$uid" >/dev/null
helper=/Library/PrivilegedHelperTools/dk.lars.vibemode.power
plist=/Library/LaunchDaemons/dk.lars.vibemode.safetynet.plist
rule=/etc/sudoers.d/vibemode
[ ! -e /private/var/db/dk.lars.vibemode.active ] || { echo "Restore sleep first." >&2; exit 1; }

# Only root can access staging. No user-controlled directory or file names.
tmp=$(mktemp -d /private/var/db/vibemode.XXXXXXXX)
trap 'rm -f "$tmp/power" "$tmp/boot.plist" "$tmp/rule"; rmdir "$tmp"' EXIT
cat > "$tmp/power" <<'POWER'
#!/bin/sh -p
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 077
marker=/private/var/db/dk.lars.vibemode.active
read_flag() {
    output=$(/usr/bin/pmset -g) || return 1
    printf '%s\n' "$output" | /usr/bin/awk '
        tolower($1)=="sleepdisabled" {
            if (++count != 1 || NF != 2 || $2 !~ /^[01]$/) invalid=1
            flag=$2
        }
        /^Currently in use:/ { current=1 }
        $1=="sleep" && $2 ~ /^[0-9]+$/ { sleep=1 }
        END {
            if (invalid || (!count && !(current && sleep))) exit 1
            print count ? flag : 0
        }'
}
[ "$#" -eq 1 ] || exit 1
case "$1" in
    1)
        [ "$(read_flag)" = 0 ] || exit 1
        # Persist ownership before the change, including for a crash during activation.
        /bin/mkdir "$marker"
        /usr/bin/pmset -a disablesleep 1
        [ "$(read_flag)" = 1 ] || exit 1
        ;;
    0)
        [ -d "$marker" ] || exit 0
        /usr/bin/pmset -a disablesleep 0
        [ "$(read_flag)" = 0 ] || exit 1
        /bin/rmdir "$marker"
        ;;
    *) exit 1 ;;
esac
POWER

cat > "$tmp/boot.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>Label</key><string>dk.lars.vibemode.safetynet</string>
    <key>ProgramArguments</key><array><string>$helper</string><string>0</string></array>
    <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
printf '#%s ALL=(root) NOPASSWD: %s 0, %s 1\n' "$uid" "$helper" "$helper" > "$tmp/rule"
/bin/sh -n "$tmp/power"
plutil -lint "$tmp/boot.plist"
visudo -cf "$tmp/rule"
chown root:wheel "$tmp/power" "$tmp/boot.plist" "$tmp/rule"
chmod 755 "$tmp/power"
chmod 644 "$tmp/boot.plist"
chmod 440 "$tmp/rule"
if launchctl print system/dk.lars.vibemode.safetynet >/dev/null 2>&1; then
    launchctl bootout system/dk.lars.vibemode.safetynet
fi
# Schedule for the next boot. Loading RunAtLoad here could race activation.
mv -f "$tmp/boot.plist" "$plist"
mv -f "$tmp/rule" "$rule"
mv -f "$tmp/power" "$helper"
echo "Installed VibeMode helper for UID $uid."
