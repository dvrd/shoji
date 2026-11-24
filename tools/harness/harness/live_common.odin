package harness

import tc "../../common"
import "core:bytes"
import "core:encoding/json"
import "core:fmt"
import "core:image/bmp"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import posix "core:sys/posix"
import "core:time"
import support "../../../src/support"

Recorded_Command :: struct {
	command: []string,
	exit_code: int,
	stdout, stderr: string,
}
Live_Report :: struct {
	status, error: string,
	fixture_pid: int,
	created_space: u64,
	dock_restart, mouse_event_tap: bool,
	binary_sha256: string,
}
Live :: struct {
	c: tc.Context,
	evidence: string,
	commands: [dynamic]Recorded_Command,
	report: Live_Report,
	cleanup_error: string,
}
Child :: struct {
	process: os.Process,
	stdout, stderr: string,
	active: bool,
	group: posix.pid_t,
}
live_command :: proc(l: ^Live, args: []string) -> (string, string) {
	r := support.process_run(l.c.executor, args, timeout = 30 * time.Second)
	append(
		&l.commands,
		Recorded_Command{support.clone_args(args), r.code, r.out, r.diagnostic},
	); if r.code != 0 {
		return r.out, support.cat(
			"command failed: ",
			args[0],
			": ",
			r.diagnostic,
			r.out,
		)
	}; return support.trim(r.out), ""
}
live_client :: proc(l: ^Live, args: ..string) -> (string, string) {
	cmd := make([dynamic]string); append(&cmd, tc.binary(l.c, "shoji"), "-m")
	append(&cmd, ..args); return live_command(l, cmd[:])
}
live_helper :: proc(l: ^Live, args: ..string) -> (string, string) {
	cmd := make([dynamic]string)
	append(&cmd, tc.binary(l.c, "harness-fixture")); append(&cmd, ..args)
	return live_command(l, cmd[:])
}
record_cleanup :: proc(l: ^Live, operation, err: string) {
	l.cleanup_error = tc.with_error(l.cleanup_error, operation, err)
}
// Odin captures return values before defers. Finalize only after the workflow
// returns so evidence and cleanup failures can determine the actual exit status.
finish_live :: proc(l: ^Live, err: string) -> string {
	if l.evidence == "" {
		return err
	}
	final: string
	save_live(l, err, &final)
	return final
}
save_live :: proc(l: ^Live, err: string, final: ^string) {
	final^ = tc.with_error(err, "cleanup", l.cleanup_error)
	final^ = tc.with_error(
		final^,
		"command evidence",
		support.write_json(support.join(l.evidence, "commands.json"), l.commands[:]),
	)
	l.report.status = final^ == "" ? "passed" : "failed"
	l.report.error = final^
	report_error := support.write_json(support.join(l.evidence, "report.json"), l.report)
	final^ = tc.with_error(final^, "report evidence", report_error)
	if report_error != "" {
		l.report.status = "failed"; l.report.error = final^
		fmt.eprintln("Live evidence incomplete:", final^)
	} else {
		fmt.println("Evidence:", l.evidence)
	}
}
prepare_live :: proc(c: tc.Context, prefix: string) -> (Live, string) {
	stage, err := support.temp(prefix); if err != "" {
		return {}, err
	}; l := Live {
		c = c,
		evidence = stage,
		report = {status = "running"},
	}; hash, hash_error := tc.digest(c, tc.binary(c, "shoji"))
	if hash_error != "" {
		err := tc.with_error("", "binary evidence", hash_error)
		save_live(&l, err, &err)
		return l, err
	}
	l.report.binary_sha256 = hash
	return l, ""
}
build_live_helper :: proc(c: tc.Context, prebuilt: bool = false) -> string {
	if prebuilt {
		path := tc.binary(c, "harness-fixture")
		if !support.regular(path) {return "prebuilt fixture must be a regular non-symlink file"}
		if _, err := tc.run(c, []string{"/usr/bin/codesign", "--verify", "--strict", path}); err != "" {return err}
		hash, err := tc.digest(c, path); if err != "" {return err}
		fmt.println("Prebuilt fixture SHA-256:", hash)
		return ""
	}
	if err := support.mkdir(tc.root_file(c, "bin")); err != "" {
		return err
	}
	args := make([dynamic]string)
	append(
		&args,
		tc.compiler(c),
		"build",
		tc.root_file(c, "tools/harness/fixtures/desktop"),
		"-warnings-as-errors",
		support.cat("-out:", tc.binary(c, "harness-fixture")),
		"-extra-linker-flags:-F/System/Library/PrivateFrameworks",
	)
	when ODIN_ARCH == .arm64 { append(&args, "-target-features:pauth") }
	_, err := tc.run(
		c,
		args[:],
		c.root,
		"",
		120 * time.Second,
		tc.compiler_env(c),
	)
	return err
}
start_child :: proc(
	l: ^Live,
	args: []string,
	name: string,
) -> (
	Child,
	string,
) {
	if support.cancelled() {
		return {}, "interrupted"
	}
	outpath, errpath :=
		support.join(l.evidence, support.cat(name, ".stdout")),
		support.join(l.evidence, support.cat(name, ".stderr"))
	out, a := os.create(outpath); if a != nil {
		return {}, "cannot create child stdout"
	}; defer os.close(out)
	stderr, b := os.create(errpath); if b != nil {
		return {}, "cannot create child stderr"
	}; defer os.close(stderr)
	child, group, err := support.process_start(
		{command = args, stdout = out, stderr = stderr},
	)
	if err != nil {
		return {}, fmt.tprintf("cannot start fixture: %v", err)
	}
	return {child, outpath, errpath, true, group}, ""
}
child_alive :: proc(child: ^Child) -> bool {
	if !child.active {
		return false
	}
	_, err := os.process_wait(child.process, 0)
	if err == .Timeout {
		return true
	}
	child.active = false; return false
}
stop_child :: proc(child: ^Child, kill: bool = false) -> string {
	alive := child_alive(child)
	if kill && alive {
		_ = os.process_kill(child.process)
	}
	err := support.stop_tree(child.process, child.group, !alive)
	child.active = false
	child.group = 0
	return err
}
first_line :: proc(child: ^Child) -> (string, string) {
	start := time.tick_now()
	for time.tick_since(start) < 8 * time.Second {
		if support.cancelled() {
			return "", "interrupted"
		}
		text, _ := support.read(child.stdout)
		if at := strings.index(text, "\n"); at >= 0 {
			return support.trim(text[:at]), ""
		}
		if !child_alive(child) {
			diagnostic, _ := support.read(child.stderr)
			return "", support.cat("fixture exited before startup: ", diagnostic)
		}
		time.sleep(50 * time.Millisecond)
	}
	return "", "fixture startup timed out"
}
parse_alpha :: proc(text: string, window: u32) -> (f64, string) {
	value: json.Value
	if err := json.unmarshal(transmute([]u8)text, &value, .JSON); err != nil {
		return 0, support.cat("invalid alpha JSON: ", text)
	}
	obj, ok := value.(json.Object); if !ok {
		return 0, "alpha observation is not an object"
	}
	id, id_ok := obj["window"].(json.Integer)
	if !id_ok || u64(id) != u64(window) {
		return 0, "alpha observation identifies a different window"
	}
	alpha: f64
	#partial switch v in obj["query_alpha"] {case json.Float:
		alpha = f64(v); case json.Integer:
		alpha = f64(v); case:
		return 0, "missing or nonnumeric query_alpha"
	}
	if math.is_nan(alpha) || math.is_inf(alpha) || alpha < 0 || alpha > 1 {
		return 0, "query_alpha must be finite and between zero and one"
	}
	return alpha, ""
}
// The Dock payload hides a window through its system alpha. No window query
// reports that value on 26B123: the window's own alpha and the query's alpha
// stay at one while nothing is drawn. The fixture's real window is flat
// magenta, so the display itself says whether it is shown.
MARKER_SAMPLE :: 24
marker_shown :: proc(pixels: []u8, channels, depth: int) -> bool {
	if channels < 3 || depth != 8 {
		return false
	}
	step := channels
	total, marked := 0, 0
	// Magenta is the same with red and blue exchanged, so the loader's
	// channel order does not matter. Only 8-bit samples are expected.
	for i := 0; i + step <= len(pixels); i += step {
		r, g, b := pixels[i], pixels[i + 1], pixels[i + 2]
		total += 1
		if r > 178 && b > 178 && g < 90 {
			marked += 1
		}
	}
	return total > 0 && marked * 10 >= total * 9
}
window_shown :: proc(l: ^Live, id: u32) -> (bool, string) {
	text, err := live_helper(l, "frame", fmt.tprintf("%d", id)); if err != "" {
		return false, err
	}
	frame: Live_Rect
	if json.unmarshal(transmute([]u8)text, &frame, .JSON) != nil {
		return false, "invalid native-frame JSON"
	}
	if frame.w < 2 * MARKER_SAMPLE || frame.h < 3 * MARKER_SAMPLE {
		return false, "owned window is too small to sample"
	}
	path := support.join(l.evidence, "shown.bmp")
	region := fmt.tprintf(
		"%d,%d,%d,%d",
		int(frame.x + frame.w / 2) - MARKER_SAMPLE / 2,
		int(frame.y + frame.h / 2) - MARKER_SAMPLE / 2,
		MARKER_SAMPLE,
		MARKER_SAMPLE,
	)
	if _, err = live_command(
		l,
		[]string{"/usr/sbin/screencapture", "-x", "-R", region, "-t", "bmp", path},
	); err != "" {
		return false, support.cat("display sample needs Screen Recording access: ", err)
	}
	// The PNG loader rejects screencapture's PNG; its BMP loads.
	img, load_error := bmp.load_from_file(path, {}, context.allocator)
	if load_error != nil || img == nil {
		return false, "display sample is not a readable image"
	}
	defer bmp.destroy(img)
	return marker_shown(bytes.buffer_to_bytes(&img.pixels), img.channels, img.depth), ""
}
Space :: struct {
	id: u64,
	visible: bool `json:"is-visible"`,
	focus: bool `json:"has-focus"`,
	fullscreen: bool `json:"is-native-fullscreen"`,
}
Space_Snapshot :: struct {
	spaces: []Space,
}
space_snapshot :: proc(l: ^Live) -> (Space_Snapshot, string) {
	text, err := live_helper(l, "spaces"); if err != "" {
		return {}, err
	}; snapshot: Space_Snapshot
	if e := json.unmarshal(transmute([]u8)text, &snapshot, .JSON); e != nil {
		return {}, "invalid Space snapshot"
	}; return snapshot, ""
}
space_ids :: proc(snapshot: Space_Snapshot) -> []u64 {
	ids := make([dynamic]u64)
	for space in snapshot.spaces { append(&ids, space.id) }; return ids[:]
}
contains_space :: proc(ids: []u64, id: u64) -> bool {
	for v in ids {
		if v == id {
			return true
		}
	}; return false
}
space_cleanup_allowed :: proc(
	created, original: u64,
	protected, current: []u64,
) -> (
	bool,
	string,
) {
	if created == 0 ||
	   created == original ||
	   contains_space(protected, created) {
		return false, "refusing to destroy a pre-existing Space"
	}
	if !contains_space(current, created) {
		return false, ""
	}
	if !contains_space(current, original) {
		return false, "original Space disappeared; refusing automatic cleanup"
	}
	return true, ""
}
restore_space :: proc(
	l: ^Live,
	created, original: u64,
	protected: []u64,
) -> string {
	state, err := space_snapshot(l); if err != "" {
		return err
	}
	should, guard := space_cleanup_allowed(
		created,
		original,
		protected,
		space_ids(state),
	); if guard != "" {
		return guard
	}; if !should {
		return ""
	}
	if _, err = live_helper(l, "space-focus", fmt.tprintf("%d", original));
	   err != "" {
		return err
	}
	_, err = live_helper(l, "space-destroy", fmt.tprintf("%d", created))
	return err
}
wait_space :: proc(l: ^Live, id: u64, present, visible: bool) -> string {
	start := time.tick_now()
	for time.tick_since(start) < 8 * time.Second {
		state, err := space_snapshot(l); if err != "" {
			return err
		}
		found := false; shown := false
		for space in state.spaces {
			if space.id == id {
				found = true; shown = space.visible
			}
		}
		if found == present && (!visible || shown) {
			return ""
		}
		time.sleep(100 * time.Millisecond)
	}
	return "timed out waiting for disposable Space state"
}
parse_id :: proc(text: string) -> (u64, string) {
	id, ok := strconv.parse_u64(support.trim(text)); if !ok || id == 0 {
		return 0, "fixture did not return a positive owned ID"
	}; return id, ""
}
