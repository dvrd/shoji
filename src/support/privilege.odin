package support

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"

// Root-only paths for the privileged commands
// ------------------------------------------------------------------------

// A sudoers rule runs one named executable as root without a password. If
// anything but root can replace that executable, a helper it starts or a
// payload it loads, every program running as the user holds root. The
// privileged commands therefore refuse to act unless each of those files,
// and every directory above it, is owned by root and closed to group and
// other writers.
//
// A build directory can never meet that. On a machine used to develop Shoji,
// root accepts the exposure once by creating this file:
//
//     sudo install -d -o root -g wheel -m 755 /Library/Shoji
//     sudo touch /Library/Shoji/allow-development-binaries
DEVELOPMENT_OVERRIDE :: "/Library/Shoji/allow-development-binaries"

root_only :: proc(uid, mode: u32) -> bool {
	return uid == 0 && mode & 0o022 == 0
}

// "" when root alone can change path and every directory above it.
root_only_path_error :: proc(path: string) -> string {
	current := real(path)
	if current == "" {
		return fmt.tprintf("%s does not exist", path)
	}
	for {
		st: posix.stat_t
		if posix.lstat(strings.clone_to_cstring(current, context.temp_allocator), &st) != .OK {
			return fmt.tprintf("cannot inspect %s", current)
		}
		uid, mode := u32(st.st_uid), u32(transmute(u16)st.st_mode)
		if !root_only(uid, mode) {
			return fmt.tprintf(
				"%s can be changed without root (owner uid %d, mode %o)",
				current,
				uid,
				mode & 0o7777,
			)
		}
		if current == "/" {
			return ""
		}
		current = filepath.dir(current)
	}
}

// "" when a privileged command may use these files. A process that is not
// root has nothing to give away.
privileged_paths_error :: proc(paths: ..string) -> string {
	if posix.geteuid() != 0 {
		return ""
	}
	failure := ""
	for path in paths {
		if path == "" {
			continue
		}
		if failure = root_only_path_error(path); failure != "" {
			break
		}
	}
	if failure == "" {
		return ""
	}
	// The override is trusted only when it is itself beyond the user's reach.
	if regular(DEVELOPMENT_OVERRIDE) && root_only_path_error(DEVELOPMENT_OVERRIDE) == "" {
		return ""
	}
	return fmt.tprintf(
		"refusing to run as root: %s. Install Shoji where only root can write, or on a development machine create %s as root (see SIP.md)",
		failure,
		DEVELOPMENT_OVERRIDE,
	)
}
