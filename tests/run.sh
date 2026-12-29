#!/bin/sh
# shellcheck disable=SC2016,SC2086,SC2012 # inner `sh -c` scripts expand their own $1; $SH may be "busybox ash" (split on purpose); ls only counts backups
# dotfiles tests: every run uses a throwaway $HOME, so nothing on this machine changes.
#   tests/run.sh            (SHELLS="dash bash" by default)
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL [%s] %s\n' "$SH" "$*"; }
check() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok; else bad "$d"; fi; }
linked() { [ "$(readlink "$H/$1")" = "$REPO/$2" ]; }
has() { printf '%s' "$1" | grep -q -- "$2"; }

suite() { # suite SHELL
	SH=$1
	H=$(mktemp -d)
	export HOME="$H" XDG_STATE_HOME="$H/.local/state" XDG_CURRENT_DESKTOP=KDE
	unset XDG_CONFIG_HOME
	i() { $SH "$REPO/install.sh" "$@"; }

	# a machine that already has some config
	mkdir -p "$H/.ssh"
	printf 'Host special\n    HostName 192.0.2.1\n    ControlPath /tmp/special-%%C\n' >"$H/.ssh/config"
	chmod 600 "$H/.ssh/config"
	echo '" my old vimrc' >"$H/.vimrc"

	i --dry-run >/dev/null
	check "dry run changes nothing" [ ! -L "$H/.vimrc" ] && check "dry run leaves ssh config alone" sh -c '! grep -q "dotfiles:" "$1"' _ "$H/.ssh/config"

	out=$(i --profile laptop)
	check "laptop: fish config linked" linked .config/fish/config.fish home/.config/fish/config.fish
	check "laptop: .profile linked" linked .profile home/.profile
	check "laptop: tmux linked" linked .config/tmux/tmux.conf home/.config/tmux/tmux.conf
	check "laptop: dotpush linked" linked .local/bin/dotpush bin/dotpush
	check "laptop: clip linked" linked .local/bin/clip bin/clip
	printf 'a b\nc' | env -u TMUX SSH_CONNECTION=x CLIP_TTY="$H/clip.out" "$REPO/bin/clip"
	check "clip: through ssh the text goes to the terminal (OSC 52)" [ "$(cat "$H/clip.out")" = "$(printf '\033]52;c;YSBiCmM=\a')" ]
	rm -f "$H/clip.out"
	check "laptop: android scripts NOT linked unless the android group is selected" [ ! -e "$H/.local/bin/android-connect.sh" ]
	check "laptop: no mise config is linked (mise keeps its own, untracked)" [ ! -e "$H/.config/mise/config.toml" ]
	check "laptop: fish notice linked" linked .config/fish/conf.d/dotfiles.fish home/.config/fish/conf.d/dotfiles.fish
	if command -v zsh >/dev/null; then check "laptop with zsh installed: .zshrc linked" linked .zshrc home/.zshrc
	else check "laptop without zsh (not macOS): no zsh files" [ ! -e "$H/.zshenv" ]; fi
	check "install records where the repo is" [ "$(cat "$H/.local/state/dotfiles/repo")" = "$REPO" ]
	check "laptop: dotpush server set uses the same tmux file" linked .config/dotpush/files/.tmux.conf home/.config/tmux/tmux.conf
	check "existing file backed up" sh -c 'grep -q "my old vimrc" "$1"/.local/state/dotfiles/backup/*/.vimrc' _ "$H"
	check "ssh include appended once" [ "$(grep -c 'dotfiles: shared defaults' "$H/.ssh/config")" = 1 ]
	check "ssh config stays mode 600" [ "$(stat -c %a "$H/.ssh/config")" = 600 ]
	check "ssh: per-host value still wins" sh -c 'ssh -G -F "$1/.ssh/config" special 2>/dev/null | grep -q "^controlpath /tmp/special-"' _ "$H"
	check "ssh: shared defaults apply elsewhere" sh -c 'ssh -G -F "$1/.ssh/config" other 2>/dev/null | grep -q "^controlmaster auto"' _ "$H"
	check "sockets dir private" [ "$(stat -c %a "$H/.ssh/sockets")" = 700 ]

	out=$(i --profile laptop)
	check "second run changes nothing" sh -c 'printf "%s" "$1" | grep -q "already up to date"' _ "$out"
	check "second run makes no new backup" [ "$(ls "$H/.local/state/dotfiles/backup" | wc -l)" = 1 ]
	check "ssh include still once" [ "$(grep -c 'dotfiles: shared defaults' "$H/.ssh/config")" = 1 ]
	check "check passes when installed" i check --profile laptop

	rm "$H/.vimrc"
	echo 'x' >"$H/.vimrc"
	check "check reports drift" sh -c '! "$@"' _ $SH "$REPO/install.sh" check --profile laptop

	# configs load in their real programs (where installed)
	check "sh files parse" dash -n "$H/.profile" "$H/.shrc"
	check "bashrc parses" bash -n "$H/.bashrc"
	if command -v python3 >/dev/null; then check "bash: Option/Ctrl+arrows, Home, End, Delete" python3 "$REPO/tests/keys.py" bash; fi
	if command -v fish >/dev/null; then check "fish files parse" fish -n "$H/.config/fish/config.fish" "$H/.config/fish/functions/fish_prompt.fish"; fi
	if command -v tmux >/dev/null; then check "tmux config loads" tmux -L dotfiles-test -f "$H/.config/tmux/tmux.conf" start \; kill-server; fi
	# Claude Code hook -> tmux tab icon
	hook="$H/.claude/hooks/tmux-claude.sh"
	check "laptop: Claude tab hook linked" linked .claude/hooks/tmux-claude.sh home/.claude/hooks/tmux-claude.sh
	check "Claude tab hook outside tmux: silent, exit 0" sh -c 'out=$(env -u TMUX -u TMUX_PANE "$1" done) && [ -z "$out" ]' _ "$hook"
	if command -v tmux >/dev/null; then
		t() { tmux -L dotfiles-claude "$@"; }
		t -f "$H/.config/tmux/tmux.conf" new-session -d -s t -n one 'sleep 60'; t new-window -t t: -n two 'sleep 60'
		pane=$(t list-panes -t t:one -F '#{pane_id}'); sock=$(t display -p '#{socket_path},#{pid},0')
		tab() { t list-windows -t t -F "$(t show -gv window-status-format)" | head -1; }
		mark() { TMUX=$sock TMUX_PANE=$pane "$hook" "$1"; }
		mark working; check "Claude tab: working" has "$(tab)" ⏳
		check "Claude tab: waiting rings the bell" has "$(mark waiting)" terminalSequence; check "Claude tab: waiting" has "$(tab)" ❓
		mark "done" >/dev/null; check "Claude tab: done" has "$(tab)" ✅
		t select-window -t t:one; sleep 0.3; check "Claude tab: opening it clears done" sh -c '! printf %s "$1" | grep -q ✅' _ "$(tab)"
		t kill-server
	fi
	if command -v python3 >/dev/null; then
		echo '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}' >"$H/claude.json"
		python3 "$REPO/scripts/claude-tmux-hooks.py" "$H/claude.json" >/dev/null
		check "Claude hooks added, own hook and settings kept" python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); h=s["hooks"]; assert s["theme"]=="dark" and h["Stop"][0]["hooks"][0]["command"]=="mine" and len(h["Stop"])==2 and len(h)==9' "$H/claude.json"
		check "Claude hooks: second run changes nothing" has "$(python3 "$REPO/scripts/claude-tmux-hooks.py" "$H/claude.json")" '^unchanged'
	fi
	if command -v nvim >/dev/null; then check "nvim config loads" nvim --clean --headless -u "$H/.config/nvim/init.lua" +q; fi
	check "git config parses" git config -f "$H/.config/git/config" --list
	# opt-in SSH login -> tmux (a stand-in tmux prints its arguments; "shell" = no switch)
	mkdir -p "$H/faketmux" "$H/.config/sh"; printf '#!/bin/sh\necho "tmux $*"\n' >"$H/faketmux/tmux"; chmod +x "$H/faketmux/tmux"
	sshlogin() { env -i HOME="$H" PATH="$H/faketmux:/usr/bin:/bin" "$@" 2>/dev/null; }
	check "ssh login without the opt-in: plain shell" has "$(sshlogin SSH_TTY=/dev/pts/9 dash -lic 'echo shell')" '^shell'
	echo 'DOTFILES_SSH_TMUX=main' >"$H/.config/sh/profile.local"
	check "ssh login with the opt-in: tmux session" has "$(sshlogin SSH_TTY=/dev/pts/9 dash -lic 'echo shell')" '^tmux new-session -A -s main$'
	check "opt-in, local login (no ssh): plain shell" has "$(sshlogin dash -lic 'echo shell')" '^shell'
	check "opt-in, ssh host <command>: plain shell" has "$(sshlogin SSH_TTY=/dev/pts/9 dash -lc 'echo shell')" '^shell'
	check "opt-in, already in tmux: plain shell" has "$(sshlogin SSH_TTY=/dev/pts/9 TMUX=x dash -lic 'echo shell')" '^shell'
	rm "$H/.config/sh/profile.local"
	# dev layer: native LSP enables only installed servers; install hints; nested tmux
	check "nvim lsp dir linked" linked .config/nvim/lsp home/.config/nvim/lsp
	if command -v nvim >/dev/null && nvim --headless -c 'if has("nvim-0.11") | qa | else | cq | endif' 2>/dev/null; then
		mkdir -p "$H/fakelsp"; printf '#!/bin/sh\nexit 0\n' >"$H/fakelsp/gopls"; chmod +x "$H/fakelsp/gopls"
		out=$(PATH="$H/fakelsp:$PATH" nvim --headless -c 'lua io.write(table.concat(vim.tbl_keys(vim.lsp._enabled_configs or {}), ","))' +q 2>&1)
		check "nvim enables gopls when its command exists" has "$out" gopls
		# the CI image ships some servers (e.g. clangd), so check the rule, not a fixed list:
		# every enabled server's command must exist
		out=$(PATH="$H/fakelsp:$PATH" nvim --headless -c 'lua local bad = {} for name in pairs(vim.lsp._enabled_configs or {}) do local c = vim.lsp.config[name] if vim.fn.executable(c.cmd[1]) ~= 1 then bad[#bad + 1] = name end end io.write(#bad == 0 and "all-installed" or table.concat(bad, ","))' +q 2>&1)
		check "nvim enables only servers whose command exists" [ "$out" = all-installed ]
	fi
	out=$(PATH="$H/fakelsp:/usr/bin:/bin" i lsp)
	check "install.sh lsp reports a missing server" has "$out" 'missing  ruff'
	check "install.sh lsp says how to add servers" has "$out" 'install.sh tools lsp:'
	if command -v tmux >/dev/null; then
		check "tmux: status bar at the bottom locally" [ "$(env -u SSH_CONNECTION tmux -L dt1 -f "$H/.config/tmux/tmux.conf" start \; show -gv status-position \; kill-server)" = bottom ]
		check "tmux: status bar on top inside ssh (nested)" [ "$(SSH_CONNECTION='1.2.3.4 1 5.6.7.8 22' tmux -L dt2 -f "$H/.config/tmux/tmux.conf" start \; show -gv status-position \; kill-server)" = top ]
	fi
	check "root prints the hook commands" sh -c '"$@" | grep -q "dash-as-sh.hook"' _ $SH "$REPO/install.sh" root

	# nothing missing: the list is empty, not a blank line (fish then said "missing" with no names)
	mkdir -p "$H/.local/state/dotfiles"; echo android >"$H/.local/state/dotfiles/groups"
	mkdir -p "$H/havebin"; for f in adb scrcpy; do printf '#!/bin/sh\n' >"$H/havebin/$f"; chmod +x "$H/havebin/$f"; done
	PATH="$H/havebin:$PATH" i --profile laptop >/dev/null
	check "nothing missing: no notice" sh -c '[ -e "$1" ] && [ ! -s "$1" ]' _ "$H/.local/state/dotfiles/missing"

	# android group: selecting it links the helper scripts
	i tools android --dry-run >/dev/null
	mkdir -p "$H/.local/state/dotfiles"; echo "core dev extra android" >"$H/.local/state/dotfiles/groups"
	i --profile laptop >/dev/null
	check "android group links the helper scripts" linked .local/bin/android-connect.sh bin/android-connect.sh

	# tools: plan split (system with root/sudo, per user with mise) on a PATH without the tool
	echo "core lsp:gopls" >"$H/.local/state/dotfiles/groups"
	out=$(i tools --dry-run)
	check "tools plan lists a missing tool" has "$out" 'missing (.*gopls'
	out=$(i tools --dry-run --user)
	check "tools --user plans mise for it" has "$out" 'per user (mise):.*go:golang.org/x/tools/gopls'
	out=$(i lsp)
	check "lsp lists servers from tools.conf" has "$out" 'gopls (gopls)'

	# privileges: a PATH without sudo/sudo-rs/run0 but with a (fake) doas picks doas
	mkdir -p "$H/nosudo"
	for f in /usr/bin/* /bin/*; do
		case ${f##*/} in sudo | sudo-rs | run0 | doas) continue ;; esac
		[ -e "$H/nosudo/${f##*/}" ] || ln -s "$f" "$H/nosudo/${f##*/}" 2>/dev/null
	done
	printf '#!/bin/sh\nexec "$@"\n' >"$H/nosudo/doas"; chmod +x "$H/nosudo/doas"
	if [ "$(id -u)" != 0 ]; then
		out=$(PATH="$H/nosudo" i tools --dry-run lsp:gopls)
		check "doas is used when there is no sudo" has "$out" 'root: doas'
		rm "$H/nosudo/doas"
		out=$(PATH="$H/nosudo" i tools --dry-run lsp:gopls)
		check "no sudo-like command: per user (mise)" has "$out" 'per user (mise)'
		out=$(PATH="$H/nosudo" i tools --dry-run --system lsp:gopls 2>&1 || true)
		check "--system without privileges explains itself" has "$out" '--system needs root'
	fi
	out=$(i tools --dry-run --sudo=sh lsp:gopls)
	check "--sudo=CMD picks the command" has "$out" 'root: sh'

	# shell notice: once per boot, re-checked with builtins, names this checkout
	echo "no-such-tool-xyz sh|zzz" >"$H/.local/state/dotfiles/missing"
	rm -f "$H/run/dotfiles-warned"; mkdir -p "$H/run"
	out=$(env -i HOME="$H" PATH="$PATH" XDG_RUNTIME_DIR="$H/run" ENV="$H/.shrc" dash -i -c 'exit' 2>&1 </dev/null)
	check "notice names the missing tool" has "$out" 'missing no-such-tool-xyz'
	check "notice skips tools that are installed (sh)" sh -c '! printf "%s" "$1" | grep -q " sh"' _ "$out"
	check "notice points at this checkout" has "$out" "$REPO/install.sh tools"
	out=$(env -i HOME="$H" PATH="$PATH" XDG_RUNTIME_DIR="$H/run" ENV="$H/.shrc" dash -i -c 'exit' 2>&1 </dev/null)
	check "notice shows only once per boot" sh -c '! printf "%s" "$1" | grep -q "^dotfiles:"' _ "$out"
	rm -f "$H/.local/state/dotfiles/repo" "$H/run/dotfiles-warned"
	out=$(env -i HOME="$H" PATH="$PATH" XDG_RUNTIME_DIR="$H/run" ENV="$H/.shrc" dash -i -c 'exit' 2>&1 </dev/null)
	check "notice without a recorded repo path prints no error" sh -c '! printf "%s" "$1" | grep -q "cannot open"' _ "$out"
	if command -v fish >/dev/null; then
		rm -f "$H/run/dotfiles-warned"
		out=$(env -i HOME="$H" PATH="$PATH" XDG_RUNTIME_DIR="$H/run" fish -i -c 'exit' 2>&1 </dev/null)
		check "fish notice names the missing tool" has "$out" 'missing no-such-tool-xyz'
	fi

	# setup with scripted answers (dry run: nothing installed or written)
	printf 'server\nn\ny\ny\nn\ngopls\nuser\nn\nn\n' >"$H/answers"
	out=$(DOTFILES_TTY="$H/answers" i setup --dry-run 2>&1)
	check "setup takes scripted answers in order" has "$out" 'which ones.*gopls'
	if [ "$(id -u)" = 0 ] || command -v sudo >/dev/null || command -v doas >/dev/null || command -v run0 >/dev/null; then
		check "setup asks system or user, and 'user' plans mise" has "$out" 'per user:.*go:golang.org/x/tools/gopls'
	fi
	out=$(i setup --yes --dry-run 2>&1)
	check "setup --yes runs on defaults" has "$out" 'done. Re-run any time'

	# uninstall: only our links + the ssh block; backups and local files stay
	echo 'mine' >"$H/.config/sh-local-marker"
	i uninstall >/dev/null
	check "uninstall removes our links" [ ! -L "$H/.config/fish/config.fish" ]
	check "uninstall removes the ssh include block" sh -c '! grep -q "dotfiles:" "$1"' _ "$H/.ssh/config"
	check "uninstall keeps the user's own ssh hosts" grep -q 'Host special' "$H/.ssh/config"
	check "uninstall keeps backups" [ -d "$H/.local/state/dotfiles/backup" ]
	check "uninstall leaves unrelated files" [ -f "$H/.config/sh-local-marker" ]
	i --profile laptop >/dev/null

	# csw's generated files, with a fake csw
	mkdir -p "$H/bin"
	printf '#!/bin/sh\necho "# generated for $2"\n' >"$H/bin/csw"
	chmod +x "$H/bin/csw"
	PATH="$H/bin:$PATH" i --profile laptop >/dev/null
	check "csw init fish written" grep -q 'generated for fish' "$H/.config/fish/functions/claude.fish"
	check "csw init sh written" grep -q 'generated for sh' "$H/.config/sh/csw.sh"

	# dotpush delivers the server set as real files (fake ssh runs the remote side here)
	mkdir -p "$H/remote" "$H/fakebin"
	printf '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done; shift; shift\nHOME=$FAKEHOME exec sh -c "$1"\n' >"$H/fakebin/ssh"
	chmod +x "$H/fakebin/ssh"
	PATH="$H/fakebin:$PATH" FAKEHOME="$H/remote" "$H/.local/bin/dotpush" srv >/dev/null
	check "dotpush: tmux arrives as a real ~/.tmux.conf" sh -c '[ -f "$1/.tmux.conf" ] && [ ! -L "$1/.tmux.conf" ]' _ "$H/remote"
	check "dotpush: clip arrives, executable" [ -x "$H/remote/.local/bin/clip" ]
	check "dotpush: nvim and vim configs arrive" [ -f "$H/remote/.config/nvim/init.lua" ] && check "dotpush: vimrc" [ -f "$H/remote/.vimrc" ]
	rm -rf "$H"

	# server profile: leaves the server's own shell files alone
	H=$(mktemp -d)
	export HOME="$H" XDG_STATE_HOME="$H/.local/state"
	unset XDG_CURRENT_DESKTOP WAYLAND_DISPLAY DISPLAY
	echo '# distro bashrc' >"$H/.bashrc"
	i >/dev/null
	check "server is the default without a desktop" linked .config/nvim/init.lua home/.config/nvim/init.lua
	check "server: .bashrc untouched" grep -q 'distro bashrc' "$H/.bashrc"
	check "server: no .profile link" [ ! -L "$H/.profile" ]
	check "server: no dotpush" [ ! -e "$H/.local/bin/dotpush" ]
	check "server: no mise config linked" [ ! -e "$H/.config/mise/config.toml" ]
	check "server: check passes" i check
	rm -rf "$H"

	# macOS (DOTFILES_OS fakes it): laptop by default, zsh reads the shared sh files
	H=$(mktemp -d)
	export HOME="$H" XDG_STATE_HOME="$H/.local/state"
	DOTFILES_OS=Darwin i >/dev/null
	check "macOS: laptop is the default" linked .profile home/.profile
	check "macOS: zsh files linked" linked .zshenv home/.zshenv && check "macOS: .zprofile" linked .zprofile home/.zprofile &&
		check "macOS: .zshrc" linked .zshrc home/.zshrc
	check "macOS: check passes" env DOTFILES_OS=Darwin $SH "$REPO/install.sh" check
	check "macOS: root has no system steps" sh -c '"$@" | grep -q "no system steps"' _ env DOTFILES_OS=Darwin $SH "$REPO/install.sh" root
	if command -v zsh >/dev/null; then
		check "zsh files parse" zsh -n "$H/.zshenv" "$H/.zprofile" "$H/.zshrc"
		# the daily full completion check must not repeat: an old dump gets a fresh date after the check
		mkdir -p "$H/.cache/dotfiles"; env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic exit >/dev/null 2>&1
		touch -d '2 days ago' "$H/.cache/dotfiles/zcompdump"
		env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic exit >/dev/null 2>&1
		check "zsh: the completion dump is refreshed after the daily check" sh -c '[ -n "$(find "$1" -mmin -5)" ]' _ "$H/.cache/dotfiles/zcompdump"
		out=$(env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic 'print -r -- "keys=${widgets[up-line-or-beginning-search]%%:*} sugg=${+functions[_zsh_autosuggest_start]} hl=${+functions[_zsh_highlight]}"' 2>/dev/null | tail -1)
		check "zsh: Up/Down history search by prefix" has "$out" 'keys=user'
		if command -v python3 >/dev/null; then check "zsh: Option/Ctrl+arrows, Home, End, Delete" python3 "$REPO/tests/keys.py" zsh; fi
		if [ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]; then check "zsh: autosuggestions loaded when installed" has "$out" 'sugg=1'; fi
		if [ -r /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]; then check "zsh: syntax highlighting loaded when installed" has "$out" 'hl=1'; fi
		out=$(env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'printf %s "$PATH"; printf " %s" "$EDITOR"')
		check "zsh (non-login, e.g. ssh host cmd) gets the login environment" has "$out" ' nvim$'
		out=$(env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic 'printf %s "$PS1"' 2>&1)
		check "interactive zsh loads .shrc without errors" sh -c '! printf "%s" "$1" | grep -qi "no such file\|error\|can.t change"' _ "$out"
		mkdir -p "$H/repo" && git -C "$H/repo" init -q -b main && : >"$H/repo/new"
		out=$(cd "$H/repo" && env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic '_dotfiles_prompt; print -r -- $PROMPT' 2>&1)
		check "zsh prompt shows the git branch and an untracked file" has "$out" '(git%F{red}≠%B%F{blue}main'
		out=$(cd "$H" && env -i HOME="$H" PATH=/usr/bin:/bin zsh -ic '_dotfiles_prompt; print -r -- $PROMPT' 2>&1)
		check "zsh prompt outside a repo has no git part" sh -c '! printf "%s" "$1" | grep -q "(git"' _ "$out"
		out=$(env -i HOME="$H" PATH=/usr/bin:/bin zsh -lic 'printf %s "$PATH"' 2>/dev/null)
		check "zsh login: ~/.local/bin stays first in a nested login shell" sh -c 'case "$1" in "$2"/.local/bin:*) ;; *) exit 1 ;; esac' _ \
			"$(env -i HOME="$H" PATH="$out" zsh -lic 'printf %s "$PATH"' 2>/dev/null)" "$H"
		# opt-in SSH login -> tmux, in ~/.zprofile (before .zshrc); only login shells
		mkdir -p "$H/faketmux" "$H/.config/sh"; printf '#!/bin/sh\necho "tmux $*"\n' >"$H/faketmux/tmux"; chmod +x "$H/faketmux/tmux"
		echo 'DOTFILES_SSH_TMUX=main' >"$H/.config/sh/profile.local"
		zl() { env -i HOME="$H" PATH="$H/faketmux:/usr/bin:/bin" SSH_TTY=/dev/pts/9 zsh "$@" 2>/dev/null; }
		check "zsh: ssh login with the opt-in: tmux session" has "$(zl -lic 'echo shell')" '^tmux new-session -A -s main$'
		check "zsh: ssh -t host zsh (not a login): plain zsh" has "$(zl -ic 'echo shell')" '^shell'
		check "zsh: ssh host <command>: plain zsh" has "$(zl -c 'echo shell')" '^shell'
	fi
	rm -rf "$H"
}

# docs/tools.md must match tools.conf (regenerate with scripts/gen-docs.sh)
DOCS=$(mktemp -d); cp -r "$REPO/." "$DOCS/"; sh "$DOCS/scripts/gen-docs.sh" >/dev/null
SH=docs
check "docs/tools.md is up to date with tools.conf" cmp -s "$DOCS/docs/tools.md" "$REPO/docs/tools.md"
rm -rf "$DOCS"

for s in ${SHELLS:-dash bash}; do
	command -v "$s" >/dev/null 2>&1 || continue
	before=$FAIL
	suite "$(command -v "$s")"
	[ "$FAIL" = "$before" ] && printf '  ok   [%s]\n' "$s"
done
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
