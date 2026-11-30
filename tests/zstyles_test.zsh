#!/usr/bin/env -S zsh -f
#
# Tests for zstyles.d/*.zsh: ssh hosts, general completion styles, fzf-tab
# previews and plugin settings.
# Run: zsh -f tests/zstyles_test.zsh
#
# Each test runs in a subshell with a temporary HOME, cache dir, PATH stubs and
# fpath stubs, against a real compinit.

typeset -g REPO_DIR=${0:A:h:h}
source $REPO_DIR/tests/lib.zsh

# load_conf: compinit, then every zstyles.d file in order, as yupps.plugin.zsh
# does.
load_conf() {
  rehash
  autoload -Uz compinit
  compinit -D -i
  local f
  for f in $REPO_DIR/zstyles.d/*.zsh(N); do source $f; done
}

# ---------------------------------------------------------------------------
# SSH (15-ssh.zsh)
# ---------------------------------------------------------------------------

# Parsing ssh configs is _zc_ssh_hosts' job (tested in completion_test.zsh).
test_ssh_zstyles_cover_ssh_family() {
  function _zc_ssh_hosts() { reply=(zbox) }
  load_conf
  local cmd
  local -a hosts users
  for cmd in ssh scp sftp rsync ssh-copy-id mosh sshfs; do
    zstyle -a ":completion::complete:${cmd}:argument-1:hosts" hosts hosts
    assert_eq "$hosts" "zbox" "hosts for $cmd"
    zstyle -a ":completion::complete:${cmd}:argument-1:users" users users
    assert_eq "$users" "root $USER" "users for $cmd"
  done
}

test_ssh_without_plugin_sets_users_only() {
  unfunction _zc_ssh_hosts 2>/dev/null
  load_conf
  local -a hosts users
  zstyle -a ':completion::complete:ssh:argument-1:hosts' hosts hosts
  assert_eq "${#hosts}" 0 hosts
  zstyle -a ':completion::complete:ssh:argument-1:users' users users
  assert_eq "$users" "root $USER" users
}

# ---------------------------------------------------------------------------
# General completion styles (10-completion.zsh)
# ---------------------------------------------------------------------------

test_approximate_scales_with_length() {
  load_conf
  local v PREFIX=abcdefghi SUFFIX=
  zstyle -s ':completion::approximate:::' max-errors v
  assert_eq "$v" "3 numeric"
}

test_topic_zstyles() {
  load_conf
  zstyle -t ':completion::complete:docker:argument-1:' option-stacking || fail docker
  zstyle -t ':completion::complete:man:argument-1:manuals' separate-sections || fail man
  zstyle -t ':completion::complete:make:argument-1:targets' call-command || fail make
  zstyle -t ':completion::complete:cd:argument-1:' squeeze-slashes || fail squeeze
  local v
  zstyle -s ':completion::complete:rm:argument-rest:' ignore-line v
  assert_eq "$v" "other" ignore-line
  zstyle -s ':completion::complete:-command-::functions' ignored-patterns v
  [[ _foo == ${~v} ]] || fail "functions ignore _*"
}

# ---------------------------------------------------------------------------
# fzf-tab previews (45-fzf-tab-previews.zsh)
# ---------------------------------------------------------------------------

test_fzf_tab_previews_defined() {
  load_conf
  local ctx v
  for ctx in \
    ':fzf-tab:complete:kill:argument-rest' \
    ':fzf-tab:complete:systemctl-status:argument-1' \
    ':fzf-tab:complete:git-log:argument-1' \
    ':fzf-tab:complete:git-diff:argument-rest' \
    ':fzf-tab:complete:git-checkout:argument-rest' \
    ':fzf-tab:complete:man:argument-1' \
    ':fzf-tab:complete:-command-:' \
    ':fzf-tab:complete:-parameter-:' \
    ':fzf-tab:complete:nvim:argument-rest' \
    ':fzf-tab:complete:cd:argument-1'; do
    zstyle -s $ctx fzf-preview v || fail "no preview for $ctx"
  done
}

# fzf-tab runs previews in a separate zsh, where this plugin's functions
# aren't defined: their ##? notes come from the files instead.
test_command_preview_shows_function_notes() {
  load_conf
  local v
  zstyle -s ':fzf-tab:complete:-command-:' fzf-preview v
  local out=$(PATH=/usr/bin:/bin /usr/bin/env -i PATH=/usr/bin:/bin zsh -fc "word=yuppssh-gui; $v")
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == $'yuppssh-gui\nrun a GUI COMMAND on HOST'*$'\n\nusage  yuppssh-gui [-i KEY] [MODE]'*'--xpra-keep'* ]] || fail "preview: $out"
}

test_yuppssh_subcommand_preview_shows_notes() {
  load_conf
  local v
  zstyle -s ':fzf-tab:complete:yuppssh:' fzf-preview v || { fail "no preview"; return }
  local out=$(/usr/bin/env -i PATH=/usr/bin:/bin zsh -fc "word=vpn; words=(yuppssh vpn); $v")
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == $'yuppssh-vpn\nroute SUBNETs'* ]] || fail "preview: $out"
  # yuppssh vpn --dns: yuppssh-vpn's notes with --dns marked
  out=$(/usr/bin/env -i PATH=/usr/bin:/bin zsh -fc "word=--dns; words=(yuppssh vpn --dns); $v")
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == $'yuppssh-vpn\n'*$'\n\u25b6 --dns  send DNS'* ]] || fail "sub preview: $out"
  # yuppssh-browser -n: its notes with -n marked
  zstyle -s ':fzf-tab:complete:yuppssh-browser:' fzf-preview v || { fail "no yuppssh-* preview"; return }
  out=$(/usr/bin/env -i PATH=/usr/bin:/bin zsh -fc "word=-n; words=(yuppssh-browser -n); $v")
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == *$'\n\u25b6 -n  tunnel only'*$'\n  -p  local SOCKS'* ]] || fail "flag preview: $out"
  zstyle -s ':fzf-tab:complete:zhelp:' fzf-preview v || { fail "no zhelp preview"; return }
  out=$(/usr/bin/env -i PATH=/usr/bin:/bin zsh -fc "word=mkcd; $v")
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == $'mkcd\ncreate DIR'* ]] || fail "zhelp preview: $out"
}

# The plugin's candidates are colored, a single group too.
test_plugin_candidates_colored() {
  load_conf
  local -a v
  local ctx
  for ctx in yuppssh-browser yuppssh zhelp; do
    zstyle -m ":fzf-tab:complete:$ctx:" single-group color || fail "$ctx: no single-group color"
    zstyle -a ":fzf-tab:complete:$ctx:" group-colors v
    assert_eq "$v[1]" $'\e[38;2;250;179;135m' "$ctx group color"
  done
  zstyle -m ':fzf-tab:complete:git:' single-group color && fail "colors git's lists too"
  return 0
}

# A per-context fzf-flags would replace the global colors from 40-fzf-tab.
test_fzf_flags_only_global() {
  stub_echo fzf
  load_conf
  local listing line
  listing=$(zstyle -L ':fzf-tab:*' fzf-flags)
  [[ -n $listing ]] || { fail "no global fzf-flags"; return; }
  for line in "${(@f)listing}"; do
    [[ $line == "zstyle ':fzf-tab:*' fzf-flags "* ]] || fail "per-context fzf-flags: $line"
  done
}

test_git_diff_preview_without_preview_columns() {
  (( $+commands[git] )) || return 0
  load_conf
  cd $SANDBOX
  git init -q repo && cd repo
  print one >| f && git add f && git -c user.name=t -c user.email=t@t commit -qm init
  print two >| f
  unset FZF_PREVIEW_COLUMNS
  local v out word=f group='[modified file]'
  zstyle -s ':fzf-tab:complete:git-diff:argument-rest' fzf-preview v
  out=$(eval $v 2>&1) || fail "preview failed: $out"
  # delta colours words separately; compare the plain text.
  out=${out//$'\e'\[[0-9;]#m/}
  [[ $out == *two* ]] || fail "diff missing: $out"
}

dir_preview() {
  local v realpath=$SANDBOX
  zstyle -s ':fzf-tab:complete:cat:argument-rest' fzf-preview v
  eval $v
}

test_dir_preview_prefers_eza() {
  stub_echo eza lsd
  load_conf
  local out=$(dir_preview)
  [[ $out == eza\ * ]] || fail "expected eza, got: $out"
}

test_dir_preview_falls_back_to_lsd() {
  stub_echo lsd
  load_conf
  path=($STUB_BIN)
  local out=$(dir_preview)
  [[ $out == lsd\ * ]] || fail "expected lsd, got: $out"
}

command_preview() {
  local v word=$1
  zstyle -s ':fzf-tab:complete:-command-:' fzf-preview v
  eval $v
}

test_command_preview_uses_offline_tldr_first() {
  stub_cmd tldr 'echo "TLDR src=$TLDR_PAGES_SOURCE_LOCATION args=$*"'
  load_conf
  local out=$(command_preview foo)
  assert_eq "$out" "TLDR src=file:///nonexistent args=--color foo"
}

test_command_preview_falls_back_without_tldr_page() {
  stub_cmd tldr 'exit 1'
  stub_cmd zzfoo
  load_conf
  rehash
  local out=$(command_preview zzfoo)
  [[ $out == "zzfoo is $STUB_BIN/zzfoo" ]] || fail "expected whence output, got: $out"
}

# ---------------------------------------------------------------------------
# zshrinkwrap (60-zshrinkwrap.zsh)
# ---------------------------------------------------------------------------

# zshrinkwrap looks its styles up in :zshrinkwrap:resize:<terminal>.
test_zshrinkwrap_strategy_none_for_every_terminal() {
  load_conf
  local term v
  for term in xterm-256color screen-256color tmux-256color ghostty WezTerm; do
    zstyle -s ":zshrinkwrap:resize:$term" strategy v || fail "no strategy for $term"
    assert_eq "$v" "none" "strategy for $term"
  done
}

# ---------------------------------------------------------------------------
# Values and uniqueness
# ---------------------------------------------------------------------------

test_zstyles_values() {
  load_conf
  local v out
  out="$(
    zstyle -L ":completion:\*" sort
    zstyle -L ":completion:\*:complete:" rehash
    zstyle -L ":completion:\*:kill:\*" command
    zstyle -L ":fzf-tab:complete:cd:\*"
    zstyle -s ":completion:*:*:*:*:processes" command v && print -r -- "processes=$v"
    zstyle -s ":completion:*:corrections" format v && print -r -- "corrections=$v"
    zstyle -t ":completion:*" keep-prefix && print keep-prefix
    zstyle -t ":completion:*" list-dirs-first && print list-dirs-first
    zstyle -t ":completion::complete:*" gain-privileges && print gain-privileges
    zstyle -t ":omz:plugins:ssh-agent" honor-existing && print ssh-honor-existing
    zstyle -t ":omz:plugins:ssh-agent" lazy && print ssh-lazy-needs-AddKeysToAgent
    zstyle -t ":omz:plugins:ssh-agent" quiet && print ssh-quiet
    zstyle -s ":fzf-tab:complete:z:x" fzf-preview v && print z-preview
    zstyle -s ":fzf-tab:complete:pushd:x" fzf-preview v && print pushd-preview
    zstyle -a ":completion:*" matcher-list v && print -r -- "matchers=$#v"
  )"
  assert_eq "$out" 'processes=ps -u $USER -o pid,%cpu,tty,cputime,cmd -w -w
corrections=[%d (errors: %e)]
keep-prefix
list-dirs-first
gain-privileges
ssh-honor-existing
ssh-quiet
z-preview
pushd-preview
matchers=4'
}

# Each context/style pair is set once, here and in 50-completion.zsh: a second
# setting silently wins.
test_each_key_set_once() {
  local dups
  dups="$(cat $REPO_DIR/zshrc.d/50-completion.zsh $REPO_DIR/zstyles.d/*.zsh |
    sed -nE "s/^[[:space:]]*zstyle[[:space:]]+(-e[[:space:]]+)?('[^']*'|\"[^\"]*\")[[:space:]]+([a-z-]+).*/\2 \3/p" |
    sort | uniq -d)"
  assert_eq "$dups" ""
}

# The plugin loads before the user's setopts (NOMATCH may still be on), and
# after other plugins that may have turned extended_glob on.
test_zstyles_source_cleanly_with_default_options() {
  local out opts
  for opts in '' 'setopt extended_glob;'; do
    out="$(zsh -f -c $opts' for f in '$REPO_DIR'/zstyles.d/*.zsh; do source $f || exit 1; done' 2>&1)" ||
      fail "sourcing failed with [$opts]: $out"
    assert_eq "$out" "" "output with [$opts]"
  done
}

# ---------------------------------------------------------------------------

run_all
