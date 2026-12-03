# shellcheck shell=bash disable=SC1090,SC1091,SC2034
# Shared interactive shell plumbing. Sourced by dot-bashrc and dot-zshrc AFTER
# they set $_RC_SHELL to "bash" or "zsh".

if [[ -z ${_RC_SHELL-} ]]; then
  echo "shellrc.sh: _RC_SHELL must be set to 'bash' or 'zsh' before sourcing" >&2
  # shellcheck disable=SC2317  # exit reached when script is executed, not sourced
  return 1 2> /dev/null || exit 1
fi

[[ -s "$HOME/.localrc" ]] && source "$HOME/.localrc"

source "$HOME/.config/dotfiles/unix/shellenv.sh"
source "$HOME/.config/dotfiles/unix/shellutils.sh"

# pinentry needs this to prompt for the gopass keyring passphrase.
if [[ -t 0 ]]; then
  GPG_TTY=$(tty)
  export GPG_TTY
fi

# WARN: don't rely on PATH alone: Mac bash non-login skips brew's .zprofile injection.
# Probe known install locations as fallback.
init_mise() {
  [[ -n ${_mise_activated-} ]] && return 0

  local bin c
  bin=$(command -v mise)
  if [[ -z $bin ]]; then
    for c in "$HOME/.local/bin/mise" /opt/homebrew/bin/mise /usr/local/bin/mise; do
      if [[ -x $c ]]; then
        bin=$c
        break
      fi
    done
  fi

  [[ -n $bin ]] || return 1
  local out
  out=$("$bin" activate "$_RC_SHELL") || return 1
  eval "$out"
  _mise_activated=1
}

# WARN: call AFTER init_mise so mise-managed nvim wins over system nvim.
# WARN: .localrc may pre-set EDITOR (sourced earlier); honor it.
init_editor() {
  if [[ -z ${EDITOR-} ]]; then
    if command -v nvim &> /dev/null; then
      EDITOR='nvim'
    elif command -v vim &> /dev/null; then
      EDITOR='vim'
    elif command -v vi &> /dev/null; then
      EDITOR='vi'
    else
      echo "init_editor: no editor found (tried nvim, vim, vi)" >&2
      return 1
    fi
  fi
  export EDITOR
  export VISUAL=$EDITOR
  export GIT_EDITOR=$EDITOR
  export KUBE_EDITOR=$EDITOR
  export SUDO_EDITOR=$EDITOR
}

git_current_branch() {
  local ref ret
  ref=$(git symbolic-ref --quiet HEAD 2> /dev/null)
  ret=$?
  if [[ $ret != 0 ]]; then
    [[ $ret == 128 ]] && return 1
    ref=$(git rev-parse --short HEAD 2> /dev/null) || return 1
  fi
  echo "${ref#refs/heads/}"
}

git_is_dirty() {
  [[ -n $(git status --porcelain 2> /dev/null) ]]
}

# Returns env category: prod / nonprod / other / (empty if ENV unset/empty)
prompt_env_category() {
  [[ -n ${ENV-} ]] || return
  case $ENV in
    *prod* | *live*)                 echo prod ;;
    *dev* | *test* | *stage* | *qa*) echo nonprod ;;
    *)                               echo other ;;
  esac
}

# Tools whose `<tool> completion <shell>` output is sourceable in both bash and zsh.
_load_eval_completions() {
  command -v kubectl &> /dev/null && source <(kubectl completion "$_RC_SHELL")
  command -v k3d     &> /dev/null && source <(k3d     completion "$_RC_SHELL")
  command -v just    &> /dev/null && source <(just --completions   "$_RC_SHELL")
  command -v fzf     &> /dev/null && eval "$(fzf --"$_RC_SHELL")"
  command -v zoxide  &> /dev/null && eval "$(zoxide init "$_RC_SHELL")"
  [[ -n ${VENVY_SRC_DIR-} && -d $VENVY_SRC_DIR ]] && source "$VENVY_SRC_DIR/completions/init.sh"
  # NVM completion is bash-syntax: only safe in bash (zsh would need bashcompinit first).
  [[ $_RC_SHELL == bash && -s "$NVM_DIR/bash_completion" ]] && source "$NVM_DIR/bash_completion"
}

init_epilogue() {
  command -v direnv &> /dev/null && eval "$(direnv hook "$_RC_SHELL")"
  [[ -f "$HOME/.config/dotfiles-private/unix/init.sh" ]] && source "$HOME/.config/dotfiles-private/unix/init.sh"
  [[ -f "$HOME/.config/dotfiles-work/unix/init.sh" ]] && source "$HOME/.config/dotfiles-work/unix/init.sh"
  command -v _localrc_after &> /dev/null && _localrc_after
}

# Sources kube-ps1 and sets shared config. Returns 0 if loaded (caller should
# update PROMPT to include $(kube_ps1)). PREFIX/SUFFIX/DIVIDER use shell-specific
# escape syntax: bash needs raw \001\002 readline markers, zsh uses %F{}.
init_kube_ps1() {
  local src="$HOME/.local/src/kube-ps1/kube-ps1.sh"
  [[ -f $src ]] || return 1
  source "$src"
  local color=154
  case ${_RC_SHELL:-} in
    bash)
      KUBE_PS1_PREFIX=$'\001\e[38;5;'"${color}"$'m\002['
      KUBE_PS1_SUFFIX=$'\001\e[38;5;'"${color}"$'m\002]\001\e[0m\002'
      KUBE_PS1_DIVIDER=$'\001\e[38;5;'"${color}"$'m\002|'
      ;;
    zsh)
      KUBE_PS1_PREFIX="%F{${color}}["
      KUBE_PS1_SUFFIX="%F{${color}}]%f"
      KUBE_PS1_DIVIDER="%F{${color}}|"
      ;;
  esac
  KUBE_PS1_CTX_COLOR=$color
  KUBE_PS1_NS_COLOR=$color
  KUBE_PS1_SYMBOL_ENABLE='false'
  KUBE_PS1_NS_ENABLE='true'
}

# WARN: must run AFTER init_epilogue. `exec tmux` would pre-empt
# direnv/kube-ps1/private-init/_localrc_after.
maybe_exec_tmux() {
  command -v tmux > /dev/null 2>&1 || return
  case $- in *i*) ;; *) return ;; esac
  case ${TERM-} in screen* | tmux*) return ;; esac
  [[ -z ${TMUX-} ]] || return
  [[ ${LOCAL_TMUX-} == true ]] || return
  # WARN: exec'd attach: any client exit (tks, detach, crash) closes the window;
  # pre-create "main" detached so a start failure is detected before exec instead
  # of killing the shell. No -A -d: -d detaches other clients of an existing session.
  tmux has-session -t "=main" 2> /dev/null || tmux new-session -d -s main 2> /dev/null
  tmux has-session -t "=main" 2> /dev/null || {
    echo "WARN: tmux failed to start; continuing without tmux (Ctrl-D to close)" >&2
    return
  }
  if [[ ${LOCAL_HERDR-} == true ]]; then
    echo "WARN: LOCAL_TMUX and LOCAL_HERDR both set; tmux wins, herdr skipped" >&2
    # Pause so the warning stays readable before tmux repaints the terminal.
    sleep 2
  fi
  exec tmux attach -t "=main"
}

# WARN: must run AFTER init_epilogue and maybe_exec_tmux (tmux wins if both flags
# set). `exec herdr` would pre-empt direnv/kube-ps1/private-init/_localrc_after.
maybe_exec_herdr() {
  command -v herdr > /dev/null 2>&1 || return
  case $- in *i*) ;; *) return ;; esac
  case ${TERM-} in screen* | tmux*) return ;; esac
  [[ -z ${HERDR_ENV-} ]] || return
  [[ ${LOCAL_HERDR-} == true ]] || return
  # WARN: exec'd attach: any client exit (detach, crash) closes the window.
  # `herdr` (bare) starts or attaches to the local session, so no pre-create
  # step: unlike tmux attach, it creates the session if none exists.
  exec herdr
}
