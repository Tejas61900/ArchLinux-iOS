export PATH="$HOME/.local/bin:$PATH"
alias ls='ls --color=auto'
alias ll='ls -lah'
eval "$(starship init zsh)"
[[ $- == *i* ]] && command -v fastfetch >/dev/null && fastfetch --logo-color-1 cyan --logo-color-2 blue
