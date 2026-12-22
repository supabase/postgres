# shellcheck shell=sh
case "$-" in
*i*) ;;
*) return 0 ;;
esac

alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias ip='ip -color=auto'
alias ll='ls -alF'

export LESS="${LESS:--iR}"

if command -v vim >/dev/null 2>&1; then
	export EDITOR="${EDITOR:-vim}"
fi
