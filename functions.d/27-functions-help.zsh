# Help for this repo's functions, read from their `##?` notes.
#
# A note is one or more `##? ` comment lines directly above a function:
#
#   ##? NAME [ARGS...] - one-line summary
#   ##? optional extra lines (usage, caveats)
#   function NAME() {
#
# zhelp reads functions.d and zshrc.d when it runs, so notes cost nothing at
# startup.

typeset -ga _zc_help_dirs=(${${(%):-%x}:A:h:h}/{functions.d,zshrc.d})

##? _zc_help_index - fill _zc_help_summary, _zc_help_notes and _zc_help_where from the notes in $_zc_help_dirs
function _zc_help_index() {
    emulate -L zsh
    setopt extended_glob
    typeset -gA _zc_help_summary=() _zc_help_notes=() _zc_help_where=()
    local file line name
    local -a block
    integer n
    for file in $^_zc_help_dirs/*.zsh(N); do
        n=0 block=()
        for line in "${(@f)"$(<$file)"}"; do
            (( n++ ))
            if [[ $line == [[:space:]]#'##?'(|' '*) ]]; then
                block+=("${${line##[[:space:]]#'##?'}# }")
                continue
            fi
            (( $#block )) || continue
            if [[ $line == (#b)[[:space:]]#function[[:space:]]##([^[:space:]\(\{]##)* ||
                  $line == (#b)[[:space:]]#([^[:space:]\(\{=]##)[[:space:]]#'()'* ]]; then
                name=$match[1]
                _zc_help_notes[$name]=${(F)block}
                _zc_help_where[$name]=$file:$n
                if [[ $block[1] == *' - '* ]]; then
                    _zc_help_summary[$name]=${block[1]#* - }
                else
                    _zc_help_summary[$name]=$block[1]
                fi
            fi
            block=()
        done
    done
}

##? _zc_help_color - succeed if help should be colored: stdout is a terminal and NO_COLOR is unset
function _zc_help_color() {
    [[ -t 1 && -z ${NO_COLOR:-} ]]
}

##? _zc_help_render [-c] TEXT - print ##? notes TEXT, colored on a terminal (always with -c):
##? the name bold cyan, its arguments yellow, options at the start of a line
##? green, heading lines (`Modes:`) bold
function _zc_help_render() {
    emulate -L zsh
    setopt extended_glob
    local color=0
    if [[ $1 == -c ]]; then
        color=1
        shift
    elif _zc_help_color; then
        color=1
    fi
    if (( ! color )); then
        print -r -- "$1"
        return
    fi
    local -a lines=("${(@f)1}")
    local e=$'\e[' r=$'\e[0m' line head args summary
    head=$lines[1]
    summary=
    if [[ $head == *' - '* ]]; then
        summary=" - ${head#* - }"
        head=${head%% - *}
    fi
    args=
    [[ $head == *' '* ]] && args=" ${e}33m${head#* }$r"
    print -r -- "${e}1;36m${head%% *}$r$args$summary"
    for line in "${(@)lines[2,-1]}"; do
        if [[ $line == (#b)([[:space:]]#)(-[^[:space:]]##(' '[A-Z][A-Z_]#)#)('  '*) ]]; then
            line="$match[1]${e}32m$match[2]$r$match[4]"
        elif [[ $line == [[:space:]]#[[:alpha:]][[:alnum:][:blank:]]#: ]]; then
            line="${e}1m$line$r"
        fi
        print -r -- "$line"
    done
}

##? zhelp [-a] [NAME] - list documented functions defined in this shell (-a includes _private ones), or show NAME's notes and where it is defined
##? NAME may be a function this shell doesn't define (a Termux-only one, say).
function zhelp() {
    emulate -L zsh
    local all=0
    if [[ $1 == -a ]]; then
        all=1
        shift
    fi
    _zc_help_index

    if (( $# )); then
        if (( ! ${+_zc_help_notes[$1]} )); then
            print -u2 -r -- "zhelp: no ##? notes for $1"
            return 1
        fi
        _zc_help_render "$_zc_help_notes[$1]"
        print -r -- ""
        if _zc_help_color; then
            print -r -- $'\e[2m'"defined in $_zc_help_where[$1]"$'\e[0m'
        else
            print -r -- "defined in $_zc_help_where[$1]"
        fi
        return 0
    fi

    local name
    local -a names
    integer width=0
    for name in ${(ko)_zc_help_summary}; do
        [[ $name == _* ]] && (( ! all )) && continue
        (( ${+functions[$name]} )) || continue
        names+=("$name")
        (( $#name > width )) && width=$#name
    done
    for name in "${names[@]}"; do
        printf '%-*s  %s\n' $width "$name" "$_zc_help_summary[$name]"
    done
}

##? _zhelp - completion for zhelp: documented public functions defined in this shell, with their summaries
function _zhelp() {
    _zc_help_index
    local name
    local -a described
    for name in ${(ko)_zc_help_summary}; do
        [[ $name == _* ]] || (( ! ${+functions[$name]} )) && continue
        described+=("${name//:/\\:}:$_zc_help_summary[$name]")
    done
    _describe -t functions 'documented function' described
}
