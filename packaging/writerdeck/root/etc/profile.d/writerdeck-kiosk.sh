# /etc/profile.d/writerdeck-kiosk.sh — sourced by the writer user's login shell on tty1 (autologin).
# writerdeck kiosk: on tty1, launch cage straight into the writing app.
#
# Debug escape: SSH in as writer, then `touch ~/.no-kiosk && pkill cage`. cage
# quits on SIGTERM, getty re-logs in, and this hook sees the flag and gives a
# plain shell.
if [ -z "$WAYLAND_DISPLAY" ] && [ -z "$DISPLAY" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ ! -f "$HOME/.no-kiosk" ]; then
    # pam_systemd/logind normally sets this up for the session
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    if [ ! -d "$XDG_RUNTIME_DIR" ]; then
        mkdir -p "$XDG_RUNTIME_DIR" && chmod 700 "$XDG_RUNTIME_DIR"
    fi
    exec cage -s /usr/bin/writerdeck
fi
