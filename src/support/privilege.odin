package support

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"

DEVELOPMENT_OVERRIDE :: "/Library/Shoji/allow-development-binaries"

root_only :: proc(uid, mode: u32) -> bool {
	return uid == 0 && mode & 0o022 == 0
}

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
	if regular(DEVELOPMENT_OVERRIDE) && root_only_path_error(DEVELOPMENT_OVERRIDE) == "" {
		return ""
	}
	return fmt.tprintf(
		"refusing to run as root: %s. Install Shoji where only root can write, or on a development machine create %s as root",
		failure,
		DEVELOPMENT_OVERRIDE,
	)
}
