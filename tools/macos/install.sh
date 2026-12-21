#!/bin/sh
set -eu

HOME_DIR=/Library/Shoji
APP="$HOME_DIR/Shoji.app"
TARGET="$APP/Contents/MacOS/shoji"

usage() {
	echo "usage: install.sh install BIN_DIR [COMMAND_DIR] | uninstall [COMMAND_DIR]" >&2
	exit 2
}

if [ "$(id -u)" = 0 ]; then
	as_root() { "$@"; }
else
	as_root() { sudo "$@"; }
fi

command_dir() {
	case "$1" in
	/*) printf '%s\n' "$1" ;;
	*) echo "the command directory must be an absolute path" >&2; exit 2 ;;
	esac
}

remove_link() {
	link="$1/shoji"
	if [ -L "$link" ] && [ "$(readlink "$link")" = "$TARGET" ]; then
		as_root rm -f "$link"
	fi
}

case "${1:-}" in
install)
	[ $# -ge 2 ] && [ $# -le 3 ] || usage
	source="$2/Shoji.app"
	commands=$(command_dir "${3:-/usr/local/bin}")
	if [ ! -x "$source/Contents/MacOS/shoji" ] || [ -L "$source" ]; then
		echo "missing $source; run task build:app" >&2
		exit 1
	fi
	/usr/bin/codesign --verify --strict "$source"
	[ "$(id -u)" = 0 ] || echo "Administrator access is needed to install into $HOME_DIR."
	as_root /usr/bin/install -d -o root -g wheel -m 755 "$HOME_DIR"
	stage="$HOME_DIR/.Shoji.app.new.$$"
	previous="$HOME_DIR/.Shoji.app.old.$$"
	as_root rm -rf "$stage" "$previous"
	as_root /usr/bin/ditto "$source" "$stage"
	as_root chown -R root:wheel "$stage"
	as_root chmod -R go-w "$stage"
	as_root /usr/bin/codesign --verify --strict "$stage"
	if [ -e "$APP" ]; then
		as_root mv "$APP" "$previous"
	fi
	as_root mv "$stage" "$APP"
	as_root rm -rf "$previous"
	as_root /usr/bin/install -d -m 755 "$commands"
	for stale in shoji-loader shoji-sa.dylib; do
		as_root rm -f "$commands/$stale"
	done
	as_root ln -sfn "$TARGET" "$commands/shoji"
	echo "Shoji installed in $APP; $commands/shoji runs it."
	case ":${PATH}:" in
	*":$commands:"*) ;;
	*) echo "Add $commands to your PATH to run shoji by name." ;;
	esac
	cat <<EOF

  A service that already exists keeps its old executable. Point it here with:

    shoji service stop
    $commands/shoji service install      (add --sa, --config as before)
    $commands/shoji service start

  macOS may ask for Accessibility approval again for the app in its new place.
  For the optional payloads, the sudoers rules name this executable:

    $(id -un) ALL=(root) NOPASSWD: $TARGET --load-sa
    $(id -un) ALL=(root) NOPASSWD: $TARGET --ws-attach
EOF
	;;
uninstall)
	[ $# -le 2 ] || usage
	commands=$(command_dir "${2:-/usr/local/bin}")
	remove_link "$commands"
	as_root rm -rf "$APP"
	as_root rmdir "$HOME_DIR" 2>/dev/null || true
	cat <<EOF
Shoji removed from $HOME_DIR.
Not removed: the launchd service (shoji service uninstall, before this),
~/.config/shoji, /etc/sudoers.d/shoji, and the WindowServer payload in
/Library/GPUBundles/ShojiWindowServerProbe.
EOF
	;;
*)
	usage
	;;
esac
