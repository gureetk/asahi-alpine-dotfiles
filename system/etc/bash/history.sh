# Bash keeps your last 10,000 commands. It saves each one straight away, so that closing a terminal
# window doesn't lose them.
HISTSIZE=10000
HISTFILESIZE=10000
HISTCONTROL=ignoreboth
shopt -s histappend checkwinsize
PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
