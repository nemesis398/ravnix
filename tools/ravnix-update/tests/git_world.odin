// The git world: the fake world with git as the real program, on
// repositories in the test's directory, and stand-ins for nix, gh and
// install that do to the files what the real ones do.
package ravnix_update_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

// A command that fails without running, once, after skip calls that went
// through.
Fail :: struct {
	prefix: string,
	skip:   int,
	done:   bool,
}

// What happens while a command runs, once: someone else's edit or push.
During :: struct {
	prefix: string,
	act:    proc(w: ^Fake_World),
	done:   bool,
}

// For each of ravnix and private: NAME is the tool's checkout, NAME.git its
// remote, other-NAME the checkout of somebody who pushes there too.
Git_World :: struct {
	t:       ^testing.T,
	root:    string,
	ravnix:  string,
	private: string,
	env:     []string,
	// The inputs have something new.
	moves:   bool,
	// What GitHub says of the branch's pull request, number 12 (OPEN, CLOSED,
	// MERGED); "" is none.
	pr:      string,
	// The branch of that pull request, "" for any name; and its head commit, ""
	// for where the branch stands on the remote.
	pr_branch: string,
	pr_head:   string,
	// What the gate says of every commit; "" is success.
	gate:    string,
	// How many commits of main GitHub says that a commit lacks; "" counts them
	// on the remote.
	behind:  string,
	fails:   [dynamic]Fail,
	during:  [dynamic]During,
}

join :: proc(parts: ..string) -> string {
	return strings.concatenate(parts)
}

put :: proc(w: ^Fake_World, path, text: string) {
	if err := os.write_entire_file(path, transmute([]byte)text); err != nil {
		testing.expectf(w.git.t, false, "cannot write %s: %v", path, err)
	}
}

read :: proc(w: ^Fake_World, path: string) -> string {
	data, err := os.read_entire_file(path, w.a)
	if err != nil {
		testing.expectf(w.git.t, false, "cannot read %s: %v", path, err)
	}
	return string(data)
}

run_git :: proc(w: ^Fake_World, dir: string, args: ..string) -> ru.Run_Result {
	argv := make([]string, len(args) + 1, w.a)
	argv[0] = "git"
	copy(argv[1:], args)
	// Far more than git needs: a machine short of memory stands still for minutes.
	return ru.run_child(argv, nil, 10 * time.Minute, 1 << 20, w.a, dir, w.git.env)
}

// must_git runs git for the test itself and returns what it printed; a
// failure fails the test.
must_git :: proc(w: ^Fake_World, dir: string, args: ..string, loc := #caller_location) -> string {
	res := run_git(w, dir, ..args)
	testing.expectf(w.git.t, res.exit_code == 0 && res.start_error == "", "git %v in %s: %s%s", args, dir, res.stderr, res.start_error, loc = loc)
	return strings.trim_space(string(res.stdout))
}

// changes is what git status says of the tracked files in dir.
changes :: proc(w: ^Fake_World, dir: string) -> string {
	return must_git(w, dir, "status", "--porcelain", "--untracked-files=no")
}

// commit_file writes file in dir and commits it alone.
commit_file :: proc(w: ^Fake_World, dir, file, text, subject: string) {
	put(w, join(dir, "/", file), text)
	must_git(w, dir, "add", file)
	must_git(w, dir, "commit", "-q", "-m", subject, "--", file)
}

// others_push is a commit somebody else brings to the remote's main.
others_push :: proc(w: ^Fake_World, repo, file, text: string) {
	dir := join(w.git.root, "/other-", repo)
	must_git(w, dir, "pull", "-q", "--ff-only", "origin", "main")
	commit_file(w, dir, file, text, join("feat: change ", file))
	must_git(w, dir, "push", "-q", "origin", "main")
}

// remote_git asks the remote of repo.
remote_git :: proc(w: ^Fake_World, repo: string, args: ..string) -> string {
	return must_git(w, join(w.git.root, "/", repo, ".git"), ..args)
}

private_lock :: proc(rev: string) -> string {
	return fmt.aprintf(`{{"nodes":{{"root":{{"inputs":{{"ravnix":"ravnix"}}}},"ravnix":{{"locked":{{"lastModified":1765324800,"rev":"%s","type":"github"}}}}}},"root":"root","version":7}}`, rev)
}

// git_env is a run's world with real repositories: two benches in ravnix,
// and a private flake that pins an older ravnix.
git_env :: proc(t: ^testing.T) -> ^Env {
	e := env_make(t)
	context.allocator = e.a
	w := e.w
	g := new(Git_World)
	w.git = g
	g.t = t
	g.moves = true
	g.root = join(e.dir, "/repos")
	g.ravnix = join(g.root, "/ravnix")
	g.private = join(g.root, "/private")
	env := make([dynamic]string)
	append(&env, join("PATH=", os.get_env("PATH", e.a)), join("HOME=", g.root), "LC_ALL=C", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_CONFIG_NOSYSTEM=1")
	append(&env, "GIT_AUTHOR_NAME=alice", "GIT_AUTHOR_EMAIL=alice@example.org", "GIT_COMMITTER_NAME=alice", "GIT_COMMITTER_EMAIL=alice@example.org")
	g.env = env[:]
	g.fails = make([dynamic]Fail)
	g.during = make([dynamic]During)
	e.r.cfg.ravnix_checkout = g.ravnix
	e.r.cfg.private_checkout = g.private
	e.r.cfg.inputs = INPUTS[:]
	e.r.cfg.gate_timeout_minutes = 90

	for dir in ([]string{"/tools/a/bench", "/tools/b/bench"}) {
		_ = os.make_directory_all(join(g.ravnix, dir))
		put(w, join(g.ravnix, dir, "/baseline.json"), "{\"instructions\": 1}\n")
	}
	put(w, join(g.ravnix, "/flake.lock"), old_lock())
	put(w, join(g.ravnix, "/flake.nix"), "{ }\n")
	_ = os.make_directory_all(g.private)
	put(w, join(g.private, "/flake.lock"), private_lock(OLD_SHA))
	put(w, join(g.private, "/huginn.nix"), "{ }\n")
	for repo in ([]string{"ravnix", "private"}) {
		dir := join(g.root, "/", repo)
		bare := join(dir, ".git")
		must_git(w, dir, "init", "-q", "-b", "main")
		must_git(w, dir, "add", ".")
		must_git(w, dir, "commit", "-q", "-m", "feat: start")
		must_git(w, g.root, "clone", "-q", "--bare", dir, bare)
		must_git(w, dir, "remote", "add", "origin", bare)
		must_git(w, dir, "fetch", "-q", "origin")
		must_git(w, dir, "branch", "-q", "-u", "origin/main")
		must_git(w, g.root, "clone", "-q", bare, join(g.root, "/other-", repo))
	}
	return e
}

git_world_run :: proc(w: ^Fake_World, cmd: ru.Cmd, line: string) -> ru.Run_Result {
	context.allocator = w.a
	g := w.git
	for &d in g.during {
		if !d.done && strings.has_prefix(line, d.prefix) {
			d.done = true
			d.act(w)
			break
		}
	}
	for &f in g.fails {
		if f.done || !strings.has_prefix(line, f.prefix) {
			continue
		}
		if f.skip > 0 {
			f.skip -= 1
			continue
		}
		f.done = true
		return answer(w, 1, "", "it failed\n")
	}
	switch cmd.argv[0] {
	case "git":
		return run_git(w, cmd.dir, ..cmd.argv[1:])
	case "install":
		put(w, join(cmd.dir, "/", cmd.argv[4]), read(w, cmd.argv[3]))
	case "nix":
		return git_world_nix(w, cmd, line)
	case "gh":
		return git_world_gh(w, cmd, line)
	}
	return {}
}

git_world_nix :: proc(w: ^Fake_World, cmd: ru.Cmd, line: string) -> ru.Run_Result {
	lock := join(cmd.dir, "/flake.lock")
	switch {
	case line == "nix flake update ravnix":
		put(w, lock, private_lock(remote_git(w, "ravnix", "rev-parse", "main")))
		return {}
	case strings.has_prefix(line, "nix flake update "):
		if w.git.moves {
			put(w, lock, new_lock())
		}
		return {}
	case strings.has_prefix(line, "nix eval .#checks."):
		return answer(w, 0, `["a-bench","a-tests","b-bench"]`, "")
	case strings.has_suffix(line, "-bench.measure"):
		out := join(w.git.root, "/measured")
		_ = os.make_directory_all(out)
		put(w, join(out, "/baseline.json"), "{\"instructions\": 2}\n")
		return answer(w, 0, join(out, "\n"), "")
	}
	return answer(w, 0, "/nix/store/aaaa-host\n", "")
}

git_world_gh :: proc(w: ^Fake_World, cmd: ru.Cmd, line: string) -> ru.Run_Result {
	other := join(w.git.root, "/other-ravnix")
	last := cmd.argv[len(cmd.argv) - 1]
	switch {
	case strings.has_prefix(line, "gh pr view ") && w.git.pr != "" && (cmd.argv[3] == "12" || w.git.pr_branch == "" || cmd.argv[3] == w.git.pr_branch):
		head := ""
		if strings.contains(line, "headRefOid") {
			head = w.git.pr_head
			if head == "" {
				name := w.git.pr_branch if w.git.pr_branch != "" else cmd.argv[3]
				head = remote_git(w, "ravnix", "for-each-ref", "--format=%(objectname)", join("refs/heads/", name))
			}
			head = join(" ", head if head != "" else OLD_SHA)
		}
		return answer(w, 0, join("12 ", w.git.pr, head, "\n"), "")
	case strings.has_prefix(line, "gh pr view "):
		return answer(w, 1, "", "no pull requests found\n")
	case strings.has_prefix(line, "gh pr create "):
		for arg, i in cmd.argv {
			if arg == "--head" && remote_git(w, "ravnix", "for-each-ref", join("refs/heads/", cmd.argv[i + 1])) == "" {
				return answer(w, 1, "", "pull request create failed: Head ref must be a branch\n")
			}
		}
		return answer(w, 0, "https://forge.example/o/ravnix/pull/12\n", "")
	case strings.has_prefix(line, "gh pr merge "):
		must_git(w, other, "pull", "-q", "--ff-only", "origin", "main")
		must_git(w, other, "fetch", "-q", "origin")
		must_git(w, other, "merge", "-q", "--no-ff", "-m", "Merge pull request 12", last)
		must_git(w, other, "push", "-q", "origin", "main")
	case strings.has_prefix(line, "gh api repos/{owner}/{repo}/compare/main..."):
		if w.git.behind != "" {
			return answer(w, 0, join(w.git.behind, "\n"), "")
		}
		sha := cmd.argv[2][strings.index(cmd.argv[2], "...") + 3:]
		return answer(w, 0, join(remote_git(w, "ravnix", "rev-list", "--count", join(sha, "..main")), "\n"), "")
	case strings.contains(line, "/git/matching-refs/"):
		return answer(w, 0, join(remote_git(w, "ravnix", "for-each-ref", "--format=%(refname)", join("refs/", cmd.argv[2][strings.index(cmd.argv[2], "heads/"):])), "\n"), "")
	case strings.has_prefix(line, "gh api -X DELETE "):
		if remote_git(w, "ravnix", "for-each-ref", last[strings.index(last, "refs/heads/"):]) == "" {
			return answer(w, 1, "", "gh: Reference does not exist (HTTP 422)\n")
		}
		must_git(w, other, "push", "-q", "origin", "--delete", last[strings.index(last, "refs/heads/"):])
	case:
		return answer(w, 0, join(w.git.gate if w.git.gate != "" else "success", "\n"), "")
	}
	return {}
}
