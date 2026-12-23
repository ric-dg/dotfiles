# bash (interactive). The login environment is in ~/.profile (POSIX, shared with dash).
[[ $- == *i* ]] || return
# shared POSIX aliases, prompt and functions
[[ -r ~/.shrc ]] && . ~/.shrc
# keys, as in zsh: Option/Alt or Ctrl + Left/Right move by word, Option/Alt + Up/Down search the history for what is
# typed (only with a terminal: `bind` complains without line editing)
if [[ -t 0 && -t 1 ]]; then
	bind '"\e[1;3D": backward-word' ; bind '"\e[1;3C": forward-word'
	bind '"\e[1;5D": backward-word' ; bind '"\e[1;5C": forward-word'
	bind '"\e[1;3A": history-search-backward' ; bind '"\e[1;3B": history-search-forward'
fi
# drop-ins: ~/.config/bash/*.sh (e.g. tool hooks), loaded in name order
for _f in ~/.config/bash/*.sh; do [[ -r $_f ]] && . "$_f"; done
unset _f
