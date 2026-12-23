#!/bin/sh
# Claude Code hook: mark this session's tmux tab. Usage: tmux-claude.sh working|waiting|done|clear
# The tab format in tmux.conf turns the pane option @claude into an icon. waiting and done also ring the bell.
[ -n "${TMUX-}" ] && [ -n "${TMUX_PANE-}" ] || exit 0
case $1 in
	clear) tmux set -pu -t "$TMUX_PANE" @claude ;;
	working) tmux set -p -t "$TMUX_PANE" @claude working ;;
	waiting | done) tmux set -p -t "$TMUX_PANE" @claude "$1" && printf '{"terminalSequence":"\\u0007"}\n' ;;
esac 2>/dev/null
exit 0
