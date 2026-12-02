#!/bin/sh
# yuppssh-proxy-shell: bin/TOOL links here on the host. Say how TOOL reaches
# the internet, then run the real TOOL (apt and apt-get get the proxy as
# options, which survive sudo; the proxy variables don't).
tool=${0##*/} dir=${0%/*}
PATH=$(printf '%s' ":$PATH:" | sed "s|:$dir:|:|g; s|^:||; s|:\$||")
url=http://127.0.0.1:@PORT@
dropin=${YUPPSSH_DOCKER_DROPIN:-/etc/systemd/system/docker.service.d/yuppssh-proxy.conf}
hosts=${YUPPSSH_HOSTS_FILE:-/etc/hosts}
registries="@REGISTRIES@"
gitmirrors="@GITMIRRORS@"
case $tool in
    apt | apt-get)
        note="its proxy options ($url)"
        set -- -o "Acquire::http::Proxy=$url" -o "Acquire::https::Proxy=$url" "$@" ;;
    docker)
        # Logins go to the session dir (removed on exit), not ~/.docker;
        # set here, after sudo, so sudo docker uses it too.
        DOCKER_CONFIG=${dir%/bin}/docker
        export DOCKER_CONFIG
        if [ -e "$dropin" ]; then
            note="the docker daemon's proxy (docker-proxy-off undoes it)"
        else
            note="nothing: the daemon pulls; run docker-proxy-on first"
        fi
        if [ -n "$registries" ] && [ -e "$dropin" ] && grep -q '# yuppssh-proxy ' "$hosts" 2>/dev/null; then
            note="$note; $registries from the registry cache"
        fi ;;
    *)
        if [ -n "${https_proxy:-}" ]; then
            note="https_proxy=$https_proxy"
            [ "$tool" = git ] && [ -n "${GIT_SSH_COMMAND:-}" ] && note="$note and GIT_SSH_COMMAND"
            [ "$tool" = git ] && [ -n "$gitmirrors" ] && [ -n "${GIT_CONFIG_COUNT:-}" ] && note="$note; fetches via the git cache on @ORIGIN@"
        else
            note="nothing: no proxy variables here (sudo drops them; use sudo -E)"
        fi ;;
esac
c= n=
if [ -t 2 ]; then
    c=$(printf '\033[1;33m') n=$(printf '\033[0m')
fi
printf '%s[yuppssh-proxy]%s %s via %s\n' "$c" "$n" "$tool" "$note" >&2
# git push: without the cache's insteadOf entries (rc.bash: BASE entries
# before them, N of them), so a push URL set by hand (remote.NAME.pushurl) that
# matches a cached prefix is not sent to the cache. Entries added after them
# are kept, shifted down.
if [ "$tool" = git ] && [ -n "${YUPPSSH_GIT_CONFIG_BASE:-}" ] && [ -n "${YUPPSSH_GIT_CONFIG_N:-}" ]; then
    sub= skip=
    for a in "$@"; do
        if [ -n "$skip" ]; then skip=; continue; fi
        case $a in
            -C | -c | --git-dir | --work-tree | --namespace | --super-prefix | --config-env | --attr-source | --shallow-file) skip=1 ;;
            -*) ;;
            *) sub=$a; break ;;
        esac
    done
    if [ "$sub" = push ]; then
        b=$YUPPSSH_GIT_CONFIG_BASE n=$YUPPSSH_GIT_CONFIG_N t=${GIT_CONFIG_COUNT:-}
        case $b$n$t in *[!0-9]* | '') ;; *)
            eval "k=\${GIT_CONFIG_KEY_$b:-}"
            if [ "$t" -ge $((b + n)) ] && [ "$n" -gt 0 ] && case $k in url.http://127.0.0.1:*) true ;; *) false ;; esac; then
                i=$((b + n))
                while [ "$i" -lt "$t" ]; do
                    j=$((i - n))
                    eval "GIT_CONFIG_KEY_$j=\$GIT_CONFIG_KEY_$i GIT_CONFIG_VALUE_$j=\$GIT_CONFIG_VALUE_$i; export GIT_CONFIG_KEY_$j GIT_CONFIG_VALUE_$j"
                    i=$((i + 1))
                done
                i=$((t - n))
                while [ "$i" -lt "$t" ]; do
                    unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"
                    i=$((i + 1))
                done
                if [ $((t - n)) -eq 0 ]; then
                    unset GIT_CONFIG_COUNT
                else
                    GIT_CONFIG_COUNT=$((t - n))
                    export GIT_CONFIG_COUNT
                fi
            fi ;;
        esac
    fi
fi
# A shipped tool is the sibling tools/bin/TOOL, whatever PATH sudo left.
shipped=${dir%/bin}/tools/bin/$tool
if [ -x "$shipped" ]; then
    if [ "$tool" = git ] && [ -z "${GIT_SSL_CAINFO:-}" ]; then
        GIT_SSL_CAINFO=${dir%/bin}/tools/share/yuppssh/cacert.pem
        for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
            [ -e "$f" ] && { GIT_SSL_CAINFO=$f; break; }
        done
        export GIT_SSL_CAINFO
    fi
    exec "$shipped" "$@"
fi
exec "$tool" "$@"
