# shellcheck shell=sh
# Interactive shell defaults for whoever opens a shell on the image.
# Installed as /etc/profile.d/14-shell-defaults.sh. Plain sh, login shells only.
case "$-" in
*i*) ;;
*) return 0 ;;
esac

# Colors
alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias ip='ip -color=auto'
alias ll='ls -alF'

# less: case-insensitive search, pass colors through
export LESS="${LESS:--iR}"

# vim is installed, so use it for crontab -e, sudoedit, git, ...
if command -v vim >/dev/null 2>&1; then
	export EDITOR="${EDITOR:-vim}"
fi
