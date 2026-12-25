# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

# Node-side helpers for the Cube AI Advisor agent (ADR 0003).
#
# Releases are signed; the key and the check both live in hex_config, not here,
# because root can edit this file. The manifest is in sha256sum's own format, so
# a customer can repeat the check with openssl and sha256sum.

ADVISOR_TRUST_ANCHOR=/etc/pki/ca-trust/source/anchors/cube-advisor.crt
# The identity an enrolled node holds. config_advisor.cpp names the same paths
# (it decides from them whether the agent should run and migrates them across
# an upgrade); repeated here because hex_sdk cannot read the C header.
ADVISOR_IDENTITY_DIR=/etc/cube/advisor-agent
ADVISOR_AGENT_CERT=$ADVISOR_IDENTITY_DIR/agent.crt
ADVISOR_AGENT_BIN=/usr/local/bin/cube-advisor-agent
# Where this node enrolled, so `advisor upgrade` knows whom to ask. Written at
# enrol from the token; older nodes fall back to the tunnel host on 443.
ADVISOR_URL_FILE=$ADVISOR_IDENTITY_DIR/advisor-url
# The agent release the Advisor named as current at the last connect. The
# agent writes it (cube-advisor-agent#52); nothing here acts on it unasked.
ADVISOR_CURRENT_RELEASE_FILE=$ADVISOR_IDENTITY_DIR/current-release
ADVISOR_AGENT_KEY=$ADVISOR_IDENTITY_DIR/agent.key
# The Advisor's SSH user CA, and the sshd drop-in that trusts it. Both are in
# config_advisor.cpp's migrate list so a console survives a firmware upgrade;
# these are the paths that write them.
ADVISOR_CONSOLE_CA=/etc/ssh/console-ca/cube-advisor.pub
ADVISOR_SSHD_DROPIN=/etc/ssh/sshd_config.d/60-cube-advisor-console.conf
# The account a console certificate authorises. CubeCOS provisions it; the
# Advisor must be configured with the same name or sshd refuses the principal.
ADVISOR_CONSOLE_ACCOUNT=advisor
ADVISOR_MANIFEST_NAME=manifest.txt
ADVISOR_SIGNATURE_NAME=manifest.txt.sig
ADVISOR_MLDSA_SIGNATURE_NAME=manifest.txt.mldsa87.sig

# The agent's own unit, shipped by cube-advisor-agent and installed with the
# image. Never enabled: hex_config decides when it runs (the advisor module's
# Commit), and advisor_agent_service_start starts it the moment a node enrols.
ADVISOR_AGENT_UNIT_NAME=cube-advisor-agent.service
ADVISOR_AGENT_UNIT=/usr/lib/systemd/system/$ADVISOR_AGENT_UNIT_NAME

# The node-local allowlist the agent may dial: symbolic name -> address. The
# Advisor never learns the address. A name missing here is one the agent
# refuses to dial, so nothing in this module repairs this file.
ADVISOR_TARGETS_FILE=/etc/cube-advisor-agent/web-targets.json

# What discovery found installed, "name host:port" per line. Only a node with
# the framework kubeconfig can see this, so it is fanned out; each node's own
# commit turns it into allowlist entries. The set, not an address: the ingress
# exists from the framework's install, before CMP is installed.
ADVISOR_DISCOVERED_FILE=/etc/cube-advisor-agent/discovered-targets

# The Advisor console origins keystone should trust for Skyline WebSSO, as the
# Advisor reported them, propagated to every control node. config_advisor.cpp
# migrates this file; the two below are rebuilt from it by advisor_sso_apply.
ADVISOR_SSO_REPORTED_FILE=/etc/cube-advisor-agent/sso-origins-reported
# Where the agent writes what the Advisor told it on connect, one
# "<target> <origin-base>" per line. Only on an enrolled node -- the agent runs
# nowhere else -- which is why the reported set is propagated from here rather
# than read directly: keystone answers on every control node, enrolled or not.
ADVISOR_SSO_AGENT_REPORT=$ADVISOR_IDENTITY_DIR/console-origins
# The agent's egress proxy, one URL; this module sends its Advisor calls
# through it too.
ADVISOR_PROXY_FILE=$ADVISOR_IDENTITY_DIR/proxy
# An enrol's scratch folders (the token's url, CA and console flag), each
# named <prefix>.XXXXXX and holding its owner's PID.
ADVISOR_TOKEN_DIR_PREFIX=/run/advisor-token
# The target whose federated login returns through the console, and the path it
# returns on. Skyline's, because it is the only cluster app that borrows
# keystone's own SAML service provider and so the only one keystone has to be
# told about.
ADVISOR_SSO_TARGET=cube-cos-skyline
ADVISOR_SSO_CALLBACK_PATH=/api/openstack/skyline/api/v1/websso
# Keycloak's admin console needs its origin listed or the session-check iframe
# 403s and the UI spins. Its built-in client, so terraform does not fight it.
ADVISOR_SSO_KEYCLOAK_CLIENT=security-admin-console
# The target whose origin Keycloak is served on. CubeCOS puts Keycloak and
# Rancher on one port, so this is the same origin the tab labels Rancher.
ADVISOR_SSO_IDP_TARGET=cube-cos-idp
ADVISOR_SSO_KEYCLOAK_CONSOLE_PATH=/auth/admin/master/console/*
ADVISOR_KEYCLOAK_PASSWORD_FILE=/etc/cube/cos/terraform/values/keycloak-admin-password.tfvars
# What was last added to that client, so withdrawing an origin removes exactly
# what this added and nothing else. Without it there is no telling an entry
# this put there from one an operator did, and tidying up would delete theirs.
ADVISOR_SSO_KEYCLOAK_STATE=/etc/cube-advisor-agent/sso-keycloak-applied
# Read by cube_mellon_wsgi.py at import and merged into trusted_dashboard.
ADVISOR_SSO_KEYSTONE_FILE=/etc/keystone/cube-advisor-origins
# Sorts after v3_mellon_keycloak_master.conf, which is what lets it win the
# MellonRedirectDomains merge for <Location /v3>.
ADVISOR_SSO_MELLON_FILE=/etc/httpd/conf.d/zz-cube-advisor-mellon.conf

# advisor_verify_release <dir> [artifact]
#
# Manifest signature against the image's key, then every digest it lists. With
# <artifact>, that one must also be named. Anything but 0 is a refusal.
advisor_verify_release()
{
    # artifact is optional; default it so a one-argument call is not an
    # unbound-variable error under set -u.
    local dir=$1 artifact=${2:-}

    if [ -z "$dir" ] ; then
        echo "Error: advisor_verify_release: no release directory given" >&2
        return 1
    fi

    # Branch rather than leaving $artifact unquoted: an empty positional would
    # be a second argument, and an unquoted one would word-split.
    if [ -n "$artifact" ] ; then
        $HEX_CFG advisor_verify_release "$dir" "$artifact"
    else
        $HEX_CFG advisor_verify_release "$dir"
    fi
}

# advisor_release_version <dir>
#
# The version a manifest records. Only call it on one advisor_verify_release
# has accepted: it reads a comment line.
advisor_release_version()
{
    local dir=$1
    awk -F': *' '/^# version:/ { print $2 ; exit }' "$dir/$ADVISOR_MANIFEST_NAME" 2>/dev/null
}

# advisor_install_release <dir> <artifact> <dest>
#
# Verifies then installs. The two are one function on purpose: an install path
# that can be called without verifying is an install path that eventually is.
advisor_install_release()
{
    local dir=$1 artifact=$2 dest=$3

    if [ -z "$artifact" ] || [ -z "$dest" ] ; then
        echo "Error: advisor_install_release: usage <dir> <artifact> <dest>" >&2
        return 1
    fi
    # Passing the artifact makes "is this file covered by the signature?" part of
    # the same verification, rather than a second check that could be skipped. A
    # file that happens to sit in a verified directory is not itself verified.
    advisor_verify_release "$dir" "$artifact" || return 1

    install -m 0755 -o root -g root "$dir/$artifact" "$dest" || return 1
    echo "Installed $artifact $(advisor_release_version "$dir") to $dest"
    return 0
}

# advisor_agent_service_start
#
# Start the tunnel now, so a freshly enrolled node connects instead of holding
# an unused identity. Started, never enabled: hex_config owns when it runs.
advisor_agent_service_start()
{
    if [ ! -r "$ADVISOR_AGENT_UNIT" ] ; then
        echo "Warning: $ADVISOR_AGENT_UNIT is missing; the tunnel cannot be started" >&2
        return 0
    fi

    # restart, not start: a forced re-enrolment replaces the identity under a
    # running agent, which otherwise keeps its old connection open and the new
    # identity never dials in. On a stopped unit restart is a start.
    if systemctl restart "$ADVISOR_AGENT_UNIT_NAME" >/dev/null 2>&1 ; then
        echo "Tunnel service started; hex_config starts it on every boot from here."
    else
        # The identity is saved and enrolment did succeed, so this must not
        # fail the command -- say what is wrong and let the operator start it.
        echo "Warning: could not start $ADVISOR_AGENT_UNIT_NAME; start it manually with: systemctl start $ADVISOR_AGENT_UNIT_NAME" >&2
    fi
    return 0
}

# advisor_cluster_id
#
# The cluster's identity for enrolment, chosen once and effectively permanent
# (the Advisor keys five tables on it). CUBE_CLUSTER_ID from the driver first --
# unique by construction -- then cubesys.controller, which is the same on every
# node but can collide across sites. Never the hostname: a 3-node cluster would
# enrol as whichever node the operator typed on.
advisor_cluster_id()
{
    local id=""

    if [ -r /etc/cube/phone-home-agent.env ] ; then
        id=$(sed -n 's/^CUBE_CLUSTER_ID=//p' /etc/cube/phone-home-agent.env | head -1)
    fi
    if [ -z "$id" ] ; then
        id=$(source /usr/sbin/hex_tuning /etc/settings.txt 2>/dev/null ; echo "${T_cubesys_controller:-}")
    fi
    # Last resort: the certificate is migrated across a firmware upgrade while
    # the two sources above are not. Last, not first -- they say what this
    # cluster is now, the certificate what it enrolled as once.
    if [ -z "$id" ] && [ -r "$ADVISOR_AGENT_CERT" ] ; then
        id=$(openssl x509 -in "$ADVISOR_AGENT_CERT" -noout -subject -nameopt multiline 2>/dev/null |
             sed -n 's/^ *organizationalUnitName *= *//p' | head -1)
    fi
    if [ -z "$id" ] ; then
        echo "Error: cannot tell which cluster this node belongs to (no CUBE_CLUSTER_ID, no cubesys.controller, no enrolled identity)" >&2
        return 1
    fi

    # It becomes a certificate CN and a URL path segment, and nothing on the
    # Advisor side validates either -- so refuse the shapes that would break
    # them here, where the message can still be useful.
    case $id in
        */*|*\ *) echo "Error: cluster id contains a character that cannot appear in a URL path: $id" >&2 ; return 1 ;;
    esac
    if [ ${#id} -gt 64 ] ; then
        echo "Error: cluster id is longer than 64 characters, which strict X.509 tooling rejects: $id" >&2
        return 1
    fi

    echo "$id"
}

# advisor_agent_arch
#
# This machine's artifact name in the manifest. An unknown architecture is a
# refusal, not a guess.
advisor_agent_arch()
{
    local m
    m=$(uname -m)
    case "$m" in
        x86_64)  echo amd64 ;;
        aarch64) echo arm64 ;;
        *)       echo "Error: no Advisor agent build for $m" >&2 ; return 1 ;;
    esac
}

# _advisor_target_name_valid <name>
#
# name is a URL path segment on the agent's own local dial API and becomes a
# JSON object key here, so both ends care about its shape.
_advisor_target_name_valid()
{
    case $1 in
        '') return 1 ;;
    esac
    case $1 in
        [a-z0-9]*) : ;;
        *) return 1 ;;
    esac
    case $1 in
        *[!a-z0-9-]*) return 1 ;;
    esac
    return 0
}

# _advisor_target_address_valid <host:port>
#
# advisor_targets_set's shape, checked silently: these lines come from
# discovery, not from someone typing.
_advisor_target_address_valid()
{
    local host port

    case $1 in
        *:*) : ;;
        *) return 1 ;;
    esac
    host=${1%:*}
    port=${1##*:}
    case $host in
        ''|*[!A-Za-z0-9.-]*) return 1 ;;
    esac
    case $port in
        ''|*[!0-9]*|0?*) return 1 ;;
    esac
    [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

# _advisor_write_file <path> <content>
#
# Atomic write (temp file in the same directory, then mv): the agent reads
# these at any moment and must never see half of one.
# _advisor_proxy
#
# The proxy in $ADVISOR_PROXY_FILE, read as the agent reads it: a bare
# host:port is http. Prints nothing when there is none.
_advisor_proxy()
{
    local p

    [ -r "$ADVISOR_PROXY_FILE" ] || return 0
    p=$(tr -d '[:space:]' < "$ADVISOR_PROXY_FILE")
    [ -n "$p" ] || return 0
    [[ "$p" == *://* ]] || p="http://$p"
    case "$p" in
        http://?*|https://?*) printf '%s\n' "$p" ;;
        *) echo "Warning: ignoring $ADVISOR_PROXY_FILE: want an http or https proxy URL" >&2 ;;
    esac
}

# _advisor_curl <curl args>
#
# curl to the Advisor, through the proxy file when there is one; otherwise
# curl's own https_proxy handling applies.
_advisor_curl()
{
    local p

    p=$(_advisor_proxy)
    if [ -n "$p" ] ; then
        curl --proxy "$p" "$@"
    else
        curl "$@"
    fi
}

# _advisor_refusal_reason <http-code> <body-file> <what>
#
# The Advisor's own reason for a refusal: a JSON body's message, or a
# one-line plain body; else a plain line naming the HTTP code. Never the raw
# body, a bare reason code ("expired") or curl's text.
_advisor_refusal_reason()
{
    local code=$1 body=$2 what=$3

    ADV_CODE="$code" ADV_WHAT="$what" PYTHONIOENCODING=utf-8 python3 -c '
import http.client, json, os, sys
code, what = os.environ["ADV_CODE"], os.environ["ADV_WHAT"]
try:
    with open(sys.argv[1], "rb") as f:
        raw = f.read(4096).decode("utf-8", "replace").strip()
except Exception:
    raw = ""
msg = ""
try:
    d = json.loads(raw)
    if isinstance(d, str):
        msg = d
    elif isinstance(d, dict):
        # message first; reason and error only as sentences, not codes.
        for k in ("message", "detail", "reason", "error"):
            v = d.get(k)
            if isinstance(v, str) and v.strip() and (k in ("message", "detail") or " " in v.strip()):
                msg = v
                break
except Exception:
    if "<" not in raw and len(raw) <= 300:
        msg = " ".join(raw.split())
msg = "".join(c for c in msg if c.isprintable()).strip()
# Go http.Error sends the bare status text ("Unauthorized"): no reason.
if code.isdigit() and msg.lower() == http.client.responses.get(int(code), "").lower():
    msg = ""
if not msg:
    if code in ("401", "403") and what == "the token":
        msg = "The enrolment token was refused."
    elif code in ("401", "403"):
        msg = "the Advisor refused %s (HTTP %s)" % (what, code)
    else:
        msg = "the Advisor answered HTTP %s" % code
print(msg)
' "$body" 2>/dev/null || echo "the Advisor refused $what (HTTP $code)"
}

# _advisor_fetch <out-file> <what> <curl-args...> <url>
#
# One request to the Advisor, through the proxy file; the body lands in
# <out-file>. On failure prints one error line and returns 4 (refused:
# 401/403), 5 (unreachable) or 1.
_advisor_fetch()
{
    local out=$1 what=$2 code
    shift 2

    code=$(_advisor_curl -s -o "$out" -w '%{http_code}' "$@" 2>/dev/null)
    case $code in
        2??) return 0 ;;
        ""|000)
            echo "Error: the Advisor at $(printf '%s' "${@: -1}" | sed -E 's#^(https?://[^/]+).*#\1#') could not be reached" >&2
            return 5 ;;
    esac
    echo "Error: $(_advisor_refusal_reason "$code" "$out" "$what")" >&2
    case $code in
        401|403) return 4 ;;
    esac
    return 1
}

_advisor_write_file()
{
    local path=$1 content=$2
    local dir tmp

    dir=$(dirname "$path")
    mkdir -p "$dir" || return 1

    tmp=$(mktemp "$dir/$(basename "$path").XXXXXX") || return 1
    if ! printf '%s\n' "$content" > "$tmp" ; then
        rm -f "$tmp"
        return 1
    fi
    if ! chmod 0644 "$tmp" || ! chown root:root "$tmp" ; then
        rm -f "$tmp"
        return 1
    fi
    if ! mv -f "$tmp" "$path" ; then
        rm -f "$tmp"
        return 1
    fi
}

# _advisor_targets_write <json>
#
# Writes the allowlist.
_advisor_targets_write()
{
    _advisor_write_file "$ADVISOR_TARGETS_FILE" "$1"
}

# advisor_discovered_set <name> <host:port> [<name> <host:port> ...]
#
# Records what discovery found, replacing the file outright: the argument list
# is the whole answer. What it becomes is advisor_targets_init's business.
advisor_discovered_set()
{
    local name target content="" nl='
'

    if [ $# -lt 2 ] || [ $(($# % 2)) -ne 0 ] ; then
        echo "Error: advisor_discovered_set: usage <name> <host:port> [<name> <host:port> ...]" >&2
        return 1
    fi

    while [ $# -ge 2 ] ; do
        name=$1 ; target=$2 ; shift 2
        if ! _advisor_target_name_valid "$name" ; then
            echo "Error: not a valid target name: $name" >&2
            return 1
        fi
        if ! _advisor_target_address_valid "$target" ; then
            echo "Error: not a literal host:port: $target" >&2
            return 1
        fi
        content="$content${content:+$nl}$name $target"
    done

    _advisor_write_file "$ADVISOR_DISCOVERED_FILE" "$content"
}

# advisor_discovered_list
#
# The recorded set, one "name host:port" per line; silent when absent (a
# cluster with no app framework). Every line is rechecked.
advisor_discovered_list()
{
    local name target extra

    [ -r "$ADVISOR_DISCOVERED_FILE" ] || return 0
    while read -r name target extra ; do
        [ -n "$name" ] && [ -n "$target" ] && [ -z "$extra" ] || continue
        _advisor_target_name_valid "$name" || continue
        _advisor_target_address_valid "$target" || continue
        echo "$name $target"
    done < "$ADVISOR_DISCOVERED_FILE"
}

# advisor_targets_init
#
# Seeds the allowlist on a node that has none: this cluster's own targets plus
# what discovery recorded here. Seeds, never reconciles -- a file already there
# is left exactly as the operator left it.
# advisor_dashboard_address
#
# Where this cluster's web UI answers: the control VIP, else this node's
# management address. Not 127.0.0.1:8080 -- that httpd answers 403.
advisor_dashboard_address()
{
    local addr

    addr=$(source /usr/sbin/hex_tuning /etc/settings.txt 2>/dev/null ; echo "${T_cubesys_control_vip:-}")
    if [ -z "$addr" ] ; then
        addr=$(source /usr/sbin/hex_tuning /etc/settings.txt 2>/dev/null
               eval echo "\${T_net_if_addr_${T_cubesys_management}:-}")
    fi
    [ -n "$addr" ] || return 1
    echo "$addr:443"
}

# advisor_own_targets
#
# What every node can name for itself: this cluster's dashboard and the
# endpoints it links out to on other ports. Each needs allowing in its own
# right -- the dashboard builds those URLs in script, so no proxy rewrites them.
advisor_own_targets()
{
    local dash addr

    dash=$(advisor_dashboard_address) || return 1
    addr="${dash%:*}"
    echo "cube-cos $dash"
    echo "cube-cos-idp $addr:10443"
    echo "cube-cos-skyline $addr:9999"
    # The ceph dashboard needs no entry: its link and its SAML consumer are on
    # haproxy's /ceph/, on the dashboard's own port.
    # Skyline's federated login leaves Skyline for keystone and then mellon.
    # Companions of cube-cos-skyline, but dialled by name, so each is listed.
    echo "cube-cos-keystone $addr:5000"
    echo "cube-cos-keystone-sso $addr:5443"
}

advisor_targets_init()
{
    local discovered own all

    [ -e "$ADVISOR_TARGETS_FILE" ] && return 0

    # awk, not a read loop: a loop on the right of a pipe runs in a subshell
    # and would leave the string it built behind in it.
    discovered=$(advisor_discovered_list | awk '{ printf ",\"%s\":\"%s\"", $1, $2 }')
    # Empty when this node has no address yet: seed no dashboard rather than
    # one that refuses every request; advisor target_set adds it once the
    # address is known.
    own=$(advisor_own_targets 2>/dev/null | awk '{ printf ",\"%s\":\"%s\"", $1, $2 }')
    all="$own$discovered"
    _advisor_targets_write "{${all#,}}"
}

# advisor_targets_list
#
# The current allowlist, one "name host:port" per line. Read with jq, not a
# regex: the file is hand-edited and reformatted by whatever touched it last.
advisor_targets_list()
{
    [ -r "$ADVISOR_TARGETS_FILE" ] || return 0
    jq -r 'to_entries[] | "\(.key) \(.value)"' "$ADVISOR_TARGETS_FILE" 2>/dev/null
}

# advisor_targets_set <name> <host:port>
#
# Adds or replaces an entry. Validated here, where the message can still help
# someone: the agent dials whatever this file says.
advisor_targets_set()
{
    local name=$1 target=$2
    local host port new rc

    if [ -z "$name" ] || [ -z "$target" ] ; then
        echo "Error: advisor_targets_set: usage <name> <host:port>" >&2
        return 1
    fi
    if ! _advisor_target_name_valid "$name" ; then
        echo "Error: target name must start with a lowercase letter or digit and contain only lowercase letters, digits and hyphens: $name" >&2
        return 1
    fi

    case $target in
        *:*) : ;;
        *) echo "Error: target must be host:port: $target" >&2 ; return 1 ;;
    esac
    host=${target%:*}
    port=${target##*:}
    # The SaaS side accepts an IPv6 pool address; a node does not. Say so,
    # rather than let this fall into the generic "not a literal host" refusal.
    case $host in
        *:*) echo "Error: IPv6 addresses are not supported as a target host (only a literal IPv4 address or hostname): $host" >&2 ; return 1 ;;
    esac
    case $host in
        ''|*[!A-Za-z0-9.-]*) echo "Error: not a literal host: $host" >&2 ; return 1 ;;
    esac
    case $port in
        ''|*[!0-9]*) echo "Error: port is not numeric: $port" >&2 ; return 1 ;;
    esac
    case $port in
        0?*) echo "Error: port must not have a leading zero: $port" >&2 ; return 1 ;;
    esac
    if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ] ; then
        echo "Error: port out of range (1-65535): $port" >&2
        return 1
    fi

    # -e: an unparseable file is a refusal, never "start from nothing". An
    # empty one still needs catching by hand -- jq calls zero inputs success.
    if [ -e "$ADVISOR_TARGETS_FILE" ] ; then
        new=$(jq -e --arg n "$name" --arg v "$target" \
              'if type == "object" then .[$n] = $v else error("not a JSON object") end' \
              "$ADVISOR_TARGETS_FILE" 2>/dev/null)
        rc=$?
    else
        new=$(jq -n -e --arg n "$name" --arg v "$target" '{($n): $v}')
        rc=$?
    fi
    if [ $rc -ne 0 ] || [ -z "$new" ] ; then
        echo "Error: $ADVISOR_TARGETS_FILE does not read as a JSON object; nothing changed" >&2
        return 1
    fi
    _advisor_targets_write "$new"
}

# advisor_targets_unset <name>
#
# Removes one entry. Removing a name that is not there is not an error -- the
# file already says what the operator wants.
advisor_targets_unset()
{
    local name=$1 new rc

    if [ -z "$name" ] ; then
        echo "Error: advisor_targets_unset: usage <name>" >&2
        return 1
    fi
    if ! _advisor_target_name_valid "$name" ; then
        echo "Error: not a valid target name: $name" >&2
        return 1
    fi

    # Nothing to remove from an allowlist that does not exist yet.
    [ -e "$ADVISOR_TARGETS_FILE" ] || return 0

    new=$(jq -e --arg n "$name" \
          'if type == "object" then del(.[$n]) else error("not a JSON object") end' \
          "$ADVISOR_TARGETS_FILE" 2>/dev/null)
    rc=$?
    if [ $rc -ne 0 ] || [ -z "$new" ] ; then
        echo "Error: $ADVISOR_TARGETS_FILE does not read as a JSON object; nothing changed" >&2
        return 1
    fi
    _advisor_targets_write "$new"
}

# advisor_targets_discover
#
# Publishes the set of web targets actually installed, from the one node with
# the kubeconfig to every node (each node's commit turns it into allowlist
# entries). Presence is decided per target from its Helm release, not the
# ingress: the ingress predates CMP's install. CMP and its IdP share one
# address deliberately -- one origin, or the OIDC state cookie is orphaned.
#
# Called by the installers and by enrolment; idempotent, last call wins. On
# this node it also sets the names outright, which does bring back a name an
# operator unset -- the caller is an install declaring that endpoint again.
# _advisor_discard_kubeconfig <path>
#
# Removes a kubeconfig this module fetched and unsets the export. No-op for the
# empty path a caller-supplied APPFW_KUBECONFIG leaves.
_advisor_discard_kubeconfig()
{
    [ -n "${1:-}" ] || return 0
    rm -f "$1"
    unset APPFW_KUBECONFIG
}

# _advisor_cmp_kubeconfig
#
# A kubeconfig for the app framework CMP runs on, for a cluster with several:
# the first with cube-portal deployed, trying "appfw" (the installer's name)
# first; with none, the first framework, for its own Keycloak.
_advisor_cmp_kubeconfig()
{
    local names fw kc first=""

    names=$($HEX_SDK app_framework_names) || return 1
    for fw in $(printf '%s\n' "$names" | grep -x appfw) $(printf '%s\n' "$names" | grep -vx appfw) ; do
        kc=$($HEX_SDK app_kubeconfig "$fw") || continue
        if APPFW_KUBECONFIG=$kc $HEX_SDK app_helm_release_deployed cube-portal ; then
            [ -n "$first" ] && rm -f "$first"
            echo "$kc"
            return 0
        fi
        if [ -z "$first" ] ; then first=$kc ; else rm -f "$kc" ; fi
    done
    [ -n "$first" ] || return 1
    echo "$first"
}

advisor_targets_discover()
{
    local addr node pairs="" kc=""

    # One kubeconfig for the three queries below, fetched here rather than in
    # each helper: they run as separate hex_sdk processes, so a helper that
    # fetched its own would authenticate to rancher three times per call.
    # Exported because that is how those processes receive it.
    if [ -z "${APPFW_KUBECONFIG:-}" ] ; then
        kc=$(_advisor_cmp_kubeconfig) || return 0
        export APPFW_KUBECONFIG=$kc
    fi

    addr=$($HEX_SDK app_ingress_address) || { _advisor_discard_kubeconfig "$kc" ; return 0 ; }
    [ -n "$addr" ] || { _advisor_discard_kubeconfig "$kc" ; return 0 ; }

    # The app framework's own Keycloak, and the CMP portal. Each is declared by
    # whatever installed it, at the moment it is found installed.
    $HEX_SDK app_helm_release_deployed keycloak && pairs="$pairs app-fw-idp $addr:443"
    $HEX_SDK app_helm_release_deployed cube-portal && pairs="$pairs cube-cmp $addr:443"
    _advisor_discard_kubeconfig "$kc"
    [ -n "$pairs" ] || return 0

    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node "$HEX_SDK advisor_discovered_set$pairs" >/dev/null 2>&1 || \
            echo "Warning: could not record the discovered targets on $node; it picks them up at its next commit" >&2
    done

    # A cluster that never enrolled must not gain an allowlist from installing
    # CMP. The fan-out above is before this guard on purpose: an install runs
    # long before enrolment, and advisor_targets_init seeds from what it left.
    [ -e "$ADVISOR_TARGETS_FILE" ] || return 0

    set -- $pairs
    while [ $# -ge 2 ] ; do
        advisor_targets_set "$1" "$2"
        shift 2
    done
    return 0
}

# _advisor_sso_origin_valid <url>
#
# A WebSSO callback URL keystone may post a token to -- the matched origin
# becomes the form action, so this authorises sending an unscoped token there.
# https only, no userinfo, no query or fragment, "*" only in the host: the
# shape keystone's patched _origin_matches compares.
_advisor_sso_origin_valid()
{
    local rest host port path

    case $1 in
        https://*) rest=${1#https://} ;;
        *) return 1 ;;
    esac
    # Anything that could move the authority: userinfo, or a second authority.
    case $rest in
        ''|*@*|*' '*|*'	'*) return 1 ;;
    esac
    path=/${rest#*/}
    host=${rest%%/*}
    [ "$host" != "$rest" ] || return 1
    # A conservative whitelist rather than a list of what to reject. These
    # strings come from the Advisor and reach keystone's config and a remote
    # shell; a callback path has no need of a quote, space or metacharacter.
    case $path in
        *[!A-Za-z0-9._~%/-]*) return 1 ;;
    esac
    case $host in
        *:*) port=${host##*:} ; host=${host%:*} ;;
        *) port= ;;
    esac
    if [ -n "$port" ] ; then
        case $port in
            ''|*[!0-9]*|0?*) return 1 ;;
        esac
        [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
    fi
    case $host in
        ''|*[!A-Za-z0-9.*-]*) return 1 ;;
    esac
    return 0
}

# _advisor_sso_base_valid <origin-base>
#
# "https://host[:port]" and nothing more -- a consumer appends its own path.
# "*" allowed in the host, for a mode that puts the session id there.
_advisor_sso_base_valid()
{
    local rest host port

    case $1 in
        https://*) rest=${1#https://} ;;
        *) return 1 ;;
    esac
    case $rest in
        ''|*/*|*@*|*' '*|*'	'*) return 1 ;;
    esac
    case $rest in
        *:*) host=${rest%:*} ; port=${rest##*:} ;;
        *) host=$rest ; port= ;;
    esac
    if [ -n "$port" ] ; then
        case $port in
            ''|*[!0-9]*|0?*) return 1 ;;
        esac
        [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
    fi
    case $host in
        ''|*[!A-Za-z0-9.*-]*) return 1 ;;
    esac
    return 0
}

# advisor_sso_reported_bases
#
# What the Advisor reported, "<target> <origin-base>" per line. The raw report
# travels, not a composed URL: keystone wants a callback URL, mellon hostnames
# without ports, Keycloak an origin with its port. Every line is rechecked --
# this file crosses a node boundary and a firmware upgrade.
advisor_sso_reported_bases()
{
    local target base extra

    [ -r "$ADVISOR_SSO_REPORTED_FILE" ] || return 0
    while read -r target base extra ; do
        [ -n "$target" ] && [ -n "$base" ] && [ -z "$extra" ] || continue
        case $target in '#'*) continue ;; esac
        _advisor_target_name_valid "$target" || continue
        _advisor_sso_base_valid "$base" || continue
        echo "$target $base"
    done < "$ADVISOR_SSO_REPORTED_FILE"
}

# advisor_sso_reported_base <target>
#
# One target's reported origin base, empty when it was not reported.
advisor_sso_reported_base()
{
    advisor_sso_reported_bases | awk -v t="$1" '$1 == t { print $2 ; exit }'
}

# advisor_sso_reported_list
#
# What keystone should trust: Skyline's callback URL, composed from the
# reported base. A session wildcard is kept -- keystone's patched matcher
# globs the host, the only form that can name a per-session origin.
advisor_sso_reported_list()
{
    local base url

    base=$(advisor_sso_reported_base "$ADVISOR_SSO_TARGET")
    [ -n "$base" ] || return 0
    url="${base%/}$ADVISOR_SSO_CALLBACK_PATH"
    _advisor_sso_origin_valid "$url" || return 0
    echo "$url"
}

# advisor_sso_effective_list
#
# What is actually trusted. The Advisor's report is the only source: it is live
# truth, and it withdraws itself when the Advisor stops claiming an origin.
advisor_sso_effective_list()
{
    advisor_sso_reported_list | awk '!seen[$0]++'
}

# advisor_sso_origins_show
#
# What this node trusts, and who said so -- an operator looking at an origin
# they did not choose needs to see that nobody here declared it.
advisor_sso_origins_show()
{
    local url

    advisor_sso_effective_list | while read -r url ; do
        echo "$url (reported by the Advisor)"
    done
}

# advisor_sso_report_read
#
# The agent's report as "<target> <origin-base>" lines this release accepts,
# whole rather than composed (see advisor_sso_reported_bases).
advisor_sso_report_read()
{
    local target base extra

    [ -r "$ADVISOR_SSO_AGENT_REPORT" ] || return 0
    while read -r target base extra ; do
        [ -n "$target" ] && [ -n "$base" ] && [ -z "$extra" ] || continue
        _advisor_target_name_valid "$target" || continue
        _advisor_sso_base_valid "$base" || continue
        echo "$target $base"
    done < "$ADVISOR_SSO_AGENT_REPORT"
}

# advisor_sso_report_apply
#
# What the agent's report turns into, cluster-wide. Called at enrolment and by
# health_advisor_repair, which is what notices a report that arrives once the
# node's fingerprint is verified. Propagated rather than read in place: the
# agent runs on enrolled nodes, keystone on every control node behind the VIP.
advisor_sso_report_apply()
{
    local node word args="" rc=0

    # Only a node holding an identity speaks for the Advisor. On any other the
    # report's absence means "no agent here", not "the Advisor reports no
    # console origin" -- and acting on that would withdraw the whole cluster's
    # trust from a node that was never told anything.
    [ -e "$ADVISOR_AGENT_CERT" ] || return 0

    # Alternating name and base, the shape advisor_discovered_set already uses
    # for the other set this fans out. Neither can carry a space: both are
    # rechecked at the far end anyway.
    for word in $(advisor_sso_report_read) ; do
        args="$args '$word'"
    done

    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! remote_run "$node" "$HEX_SDK advisor_sso_reported_set$args && $HEX_SDK advisor_sso_apply" >/dev/null 2>&1 ; then
            echo "Warning: could not carry the Advisor's console origins to $node; Skyline federated login will fail whenever that node answers" >&2
            rc=1
        fi
    done
    return $rc
}

# advisor_sso_reported_set [<target> <origin-base> ...]
#
# Records the Advisor's report on this node. No arguments withdraws it, which
# is what a report naming no console origin means.
advisor_sso_reported_set()
{
    local target base content="" nl='
'

    if [ $(($# % 2)) -ne 0 ] ; then
        echo "Error: advisor_sso_reported_set: usage [<target> <origin-base> ...]" >&2
        return 1
    fi
    while [ $# -ge 2 ] ; do
        target=$1 ; base=$2 ; shift 2
        if ! _advisor_target_name_valid "$target" ; then
            echo "Error: not a valid target name: $target" >&2
            return 1
        fi
        if ! _advisor_sso_base_valid "$base" ; then
            echo "Error: not an https origin base: $base" >&2
            return 1
        fi
        content="$content${content:+$nl}$target $base"
    done

    if [ -z "$content" ] ; then
        rm -f "$ADVISOR_SSO_REPORTED_FILE"
        return 0
    fi
    _advisor_write_file "$ADVISOR_SSO_REPORTED_FILE" "$content"
}

# _advisor_sso_hosts
#
# The host of each trusted origin, deduplicated -- what mellon matches on.
_advisor_sso_hosts()
{
    local url host

    advisor_sso_effective_list | while read -r url ; do
        host=${url#https://}
        host=${host%%/*}
        echo "${host%:*}"
    done | sort -u
}

# _advisor_keycloak_token <base-url>
#
# An admin token for the local Keycloak, from the password terraform keeps.
# Empty on any failure: every caller then leaves Keycloak alone.
_advisor_keycloak_token()
{
    local base=$1 pw

    pw=$(sed -n 's/^keycloak_admin_password *= *"\?\([^"]*\)"\?.*/\1/p' \
         "$ADVISOR_KEYCLOAK_PASSWORD_FILE" 2>/dev/null)
    [ -n "$pw" ] || return 0

    curl -sk --max-time 20 \
        -d "client_id=admin-cli" -d "username=admin" --data-urlencode "password=$pw" \
        -d "grant_type=password" \
        "$base/auth/realms/master/protocol/openid-connect/token" 2>/dev/null |
        sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p'
}

# advisor_sso_keycloak_apply
#
# Lets Keycloak's admin console load on the Advisor's console origins: its
# client's web origins are derived from this cluster's own address, so the
# Advisor's is refused and the session-check iframe 403s.
#
# Idempotent, and removes only origins it added (recorded in
# ADVISOR_SSO_KEYCLOAK_STATE). Best effort: an unreachable Keycloak must not
# fail a commit.
advisor_sso_keycloak_apply()
{
    local base tok cid origins prev

    base=$(advisor_dashboard_address 2>/dev/null) || return 0
    base="https://${base%:*}:10443"
    tok=$(_advisor_keycloak_token "$base")
    [ -n "$tok" ] || return 0

    # jq, not a regex: the client object nests other objects with their own
    # "id", and a greedy match picks the last one -- which is a real client id,
    # so the write lands on some other client and quietly does nothing here.
    cid=$(curl -sk --max-time 20 -H "Authorization: Bearer $tok" \
          "$base/auth/admin/realms/master/clients?clientId=$ADVISOR_SSO_KEYCLOAK_CLIENT" 2>/dev/null |
          jq -r '.[0].id // empty' 2>/dev/null)
    [ -n "$cid" ] || return 0

    # The identity provider's own origin, with its port: Keycloak compares the
    # browser's Origin header, which carries one. Not _advisor_sso_hosts --
    # that drops the port because mellon matches hostnames, and an origin
    # without a port matches nothing here.
    origins=$(advisor_sso_reported_base "$ADVISOR_SSO_IDP_TARGET")
    prev=$(tr '\n' ' ' < "$ADVISOR_SSO_KEYCLOAK_STATE" 2>/dev/null)

    curl -sk --max-time 20 -H "Authorization: Bearer $tok" \
        "$base/auth/admin/realms/master/clients/$cid" 2>/dev/null |
        ADVISOR_ORIGINS="$origins" ADVISOR_PREV="$prev" \
        ADVISOR_CONSOLE_PATH="$ADVISOR_SSO_KEYCLOAK_CONSOLE_PATH" \
        python3 -c '
import json, os, sys

path = os.environ["ADVISOR_CONSOLE_PATH"]
want = set(os.environ["ADVISOR_ORIGINS"].split())
# Only what this added before may be taken away. Anything else in the client
# was put there by somebody else and is not ours to tidy up.
stale = set(os.environ["ADVISOR_PREV"].split()) - want

try:
    c = json.load(sys.stdin)
except Exception:
    sys.exit(1)

c["webOrigins"] = sorted((set(c.get("webOrigins", [])) - stale) | want)
c["redirectUris"] = sorted(
    (set(c.get("redirectUris", [])) - {o + path for o in stale}) | {o + path for o in want})
json.dump(c, sys.stdout)
' > /tmp/.advisor-kc-client.$$ 2>/dev/null

    # -f, so an HTTP error is a failure: without it curl exits 0 on a 4xx and
    # the state below records an origin Keycloak never accepted.
    if [ -s /tmp/.advisor-kc-client.$$ ] &&
       curl -skf --max-time 20 -X PUT -H "Authorization: Bearer $tok" \
           -H "Content-Type: application/json" --data @/tmp/.advisor-kc-client.$$ \
           "$base/auth/admin/realms/master/clients/$cid" >/dev/null 2>&1 ; then
        # Recorded only once Keycloak accepted it, so a failed push does not
        # leave this believing it added something it did not.
        if [ -n "$origins" ] ; then
            _advisor_write_file "$ADVISOR_SSO_KEYCLOAK_STATE" "$origins"
        else
            rm -f "$ADVISOR_SSO_KEYCLOAK_STATE"
        fi
    fi
    rm -f /tmp/.advisor-kc-client.$$
    return 0
}

# advisor_sso_apply
#
# Rebuilds the two files Skyline's WebSSO needs from the recorded origins, and
# writes them only when they changed. Both are derived, so neither is migrated.
#
#   keystone   cube_mellon_wsgi.py merges this into trusted_dashboard at import;
#              keystone.conf cannot carry it (config_keystone.cpp owns
#              [federation]).
#   mellon     a later <Location /v3> wins the MellonRedirectDomains merge, so
#              v3_mellon_keycloak_master.conf stays keystone_idp's.
advisor_sso_apply()
{
    local origins hosts keystone_body mellon_body

    origins=$(advisor_sso_effective_list)
    hosts=$(_advisor_sso_hosts)

    keystone_body=$origins
    if [ -n "$hosts" ] ; then
        # [self] is mellon's default and is dropped the moment this directive
        # is given at all; keystone's own redirects need it back.
        mellon_body="<Location /v3>
    MellonRedirectDomains [self] $(echo $hosts)
</Location>"
    else
        mellon_body=""
    fi

    if _advisor_sso_file_changed "$ADVISOR_SSO_KEYSTONE_FILE" "$keystone_body" ; then
        if [ -n "$keystone_body" ] ; then
            _advisor_write_file "$ADVISOR_SSO_KEYSTONE_FILE" "$keystone_body" || return 1
        else
            rm -f "$ADVISOR_SSO_KEYSTONE_FILE"
        fi
        # The shim reads the file at import, so the running workers keep the
        # old list until they are replaced. httpd only proxies to them.
        if systemctl is-active --quiet openstack-keystone ; then
            systemctl restart openstack-keystone
        fi
    fi

    # Keycloak keeps its allowlist in its own database, not in a file here, so
    # there is nothing to compare -- the call is idempotent instead.
    advisor_sso_keycloak_apply

    if _advisor_sso_file_changed "$ADVISOR_SSO_MELLON_FILE" "$mellon_body" ; then
        if [ -n "$mellon_body" ] ; then
            _advisor_write_file "$ADVISOR_SSO_MELLON_FILE" "$mellon_body" || return 1
        else
            rm -f "$ADVISOR_SSO_MELLON_FILE"
        fi
        if systemctl is-active --quiet httpd ; then
            systemctl reload httpd
        fi
    fi
    return 0
}

# _advisor_sso_file_changed <path> <content>
#
# True when writing <content> would change <path> ("should not exist" is empty
# content). Not an optimisation: restarting keystone drops logins in progress.
_advisor_sso_file_changed()
{
    local path=$1 content=$2

    if [ -z "$content" ] ; then
        [ -e "$path" ]
        return
    fi
    [ -r "$path" ] || return 0
    [ "$(cat "$path")" != "$content" ]
}

# advisor_enroll <server> <version> [<ca-file>] [force]
#
# Fetch the release, verify it against the image's key, install the agent, enrol
# this cluster. The token's secret comes on stdin: never argv, the environment
# or a file. Every step fails closed -- a half-install is worse than a clean failure.
# advisor_trust_ca <ca-file>
#
# Installs the Advisor's CA into the system trust store: curl and the agent
# both read it, neither takes a CA path, and -k is not an option with a bearer
# token on the request. Not migrated across a firmware upgrade -- this is
# enrolment-time trust; the tunnel pins the enrollment CA, which is migrated.
advisor_trust_ca()
{
    local ca=$1

    [ -n "$ca" ] || return 0
    if [ ! -r "$ca" ] ; then
        echo "Error: cannot read the Advisor CA file: $ca" >&2
        return 1
    fi
    # A file that is not a certificate would install cleanly and then fail
    # every TLS handshake with nothing pointing back here.
    if ! openssl x509 -in "$ca" -noout >/dev/null 2>&1 ; then
        echo "Error: $ca is not a PEM certificate" >&2
        return 1
    fi
    install -m 0644 "$ca" "$ADVISOR_TRUST_ANCHOR" || return 1
    if ! update-ca-trust extract >/dev/null 2>&1 ; then
        echo "Error: could not rebuild this node's trust store" >&2
        rm -f "$ADVISOR_TRUST_ANCHOR"
        return 1
    fi
    echo "Trusting the Advisor's CA from $ca."
    return 0
}

# advisor_console_trust <ca-file>
#
# Makes sshd accept the console certificates the Advisor mints. The CA arrives
# with the identity (agent 0.4.14), so enrolment is the only caller. Both files
# are migrated, so they survive a firmware upgrade.
advisor_console_trust()
{
    local ca=$1

    if [ -z "$ca" ] || [ ! -r "$ca" ] ; then
        echo "Error: cannot read the console CA file: ${ca:-<none>}" >&2
        return 1
    fi
    # One public key in sshd's own authorized-keys form. A private key, or a
    # certificate, would install cleanly and then fail every login with
    # nothing pointing back here.
    if ! ssh-keygen -l -f "$ca" >/dev/null 2>&1 ; then
        echo "Error: $ca is not an SSH public key" >&2
        return 1
    fi
    case $(head -1 "$ca") in
        ssh-*|ecdsa-*|sk-*) : ;;
        *) echo "Error: $ca is not a public key line sshd can read" >&2 ; return 1 ;;
    esac

    mkdir -p "$(dirname "$ADVISOR_CONSOLE_CA")" || return 1
    install -m 0644 "$ca" "$ADVISOR_CONSOLE_CA" || return 1

    # The drop-in is written rather than appended to sshd_config: an append
    # would duplicate on every re-run, and 50-redhat.conf is not ours to edit.
    cat > "$ADVISOR_SSHD_DROPIN" <<EOF
# Managed by CubeCOS. Trusts the Cube AI Advisor's console CA for the
# $ADVISOR_CONSOLE_ACCOUNT account only, so a certificate it signs cannot be
# presented as any other user.
TrustedUserCAKeys $ADVISOR_CONSOLE_CA
Match User $ADVISOR_CONSOLE_ACCOUNT
    AuthorizedPrincipalsCommand /bin/echo $ADVISOR_CONSOLE_ACCOUNT
    AuthorizedPrincipalsCommandUser nobody
EOF
    chmod 0600 "$ADVISOR_SSHD_DROPIN"

    # A drop-in sshd refuses to parse would take sshd down on its next
    # restart, which is a far worse outcome than a console that does not work.
    if ! sshd -t 2>/dev/null ; then
        rm -f "$ADVISOR_SSHD_DROPIN"
        echo "Error: sshd rejected the console configuration; nothing was changed" >&2
        return 1
    fi
    systemctl reload sshd >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || {
        echo "Warning: could not reload sshd; the console starts working after the next reload" >&2
    }
    echo "This node now accepts Advisor console sessions as $ADVISOR_CONSOLE_ACCOUNT."
    return 0
}

# _advisor_token_decode <out-dir>
#
# Reads a pasted token on stdin, writes its url, ca and console files and
# prints its secret, which is never written. python, not cut: the token is
# gzipped JSON behind "cubeadv1.", a format not a delimiter.
_advisor_token_decode()
{
    local dir=$1

    ADV_DIR="$dir" python3 -c '
import base64, gzip, json, os, sys

tok = "".join(sys.stdin.read(65536).split())
prefix = "cubeadv1."
if not tok.startswith(prefix):
    sys.stderr.write("not an enrolment token\n"); sys.exit(1)
try:
    body = tok[len(prefix):]
    raw = gzip.decompress(base64.urlsafe_b64decode(body + "=" * (-len(body) % 4)))
    e = json.loads(raw)
except Exception:
    sys.stderr.write("the token is malformed\n"); sys.exit(1)

url, secret = e.get("url", ""), e.get("s", "")
if not url.startswith("https://") or not secret:
    sys.stderr.write("the token carries no https URL or no secret\n"); sys.exit(1)

d = os.environ["ADV_DIR"]
def put(name, text, mode):
    path = os.path.join(d, name)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w") as f:
        f.write(text)

put("url", url, 0o600)
put("console", "true" if e.get("console") else "false", 0o600)
# Optional: a deployment behind a real terminator is covered by the system
# store and the token says nothing here.
if e.get("serverCa"):
    put("ca", e["serverCa"], 0o600)
print(secret)
' || return 1
}

# advisor_enroll_token [force] [<version>]
#
# Enrol from the token on stdin, which the operator pasted: the token names the Advisor, carries the
# certificate to verify it and holds the secret, and the node asserts its own
# cluster id (cube-ai-advisor#242). A blank <version> asks the Advisor which
# release is current -- the token cannot name one, it is issued earlier.
# advisor_current_release <server> [<ca-file>]
#
# GET /api/v1/releases/current, authenticated by the token's secret on stdin,
# which asking does not spend. <ca-file> verifies the Advisor without trusting it.
#
# Returns 1 when no release is named, else as _advisor_fetch.
advisor_current_release()
{
    local server=$1 ca=${2:-} secret body rc cacert=()

    IFS= read -r secret
    [ -n "$ca" ] && cacert=(--cacert "$ca")
    body=$(mktemp) || return 1
    # The header comes from a pipe: never in curl's argv.
    _advisor_fetch "$body" "the token" --max-time 30 "${cacert[@]}" \
        -H @<(printf 'Authorization: Bearer %s\n' "$secret") \
        "$server/api/v1/releases/current"
    rc=$?
    if [ $rc -eq 0 ] ; then
        python3 -c '
import json, sys
try:
    v = json.load(sys.stdin).get("version", "")
except Exception:
    v = ""
print(v) if v else sys.exit(1)
' < "$body" || rc=1
    fi
    rm -f "$body"
    return $rc
}

# advisor_fingerprint [<fingerprint>]
#
# This node's identity fingerprint in the eleven numbered groups the Advisor
# shows, to read out group by group or paste into its compare box.
advisor_fingerprint()
{
    local fp=$1

    if [ -z "$fp" ] ; then
        if [ ! -x /usr/local/bin/cube-advisor-agent ] ; then
            echo "Error: the Advisor agent is not installed on this node" >&2
            return 1
        fi
        fp=$(/usr/local/bin/cube-advisor-agent status 2>/dev/null | awk '/^Fingerprint:/ { sub(/^Fingerprint: */, "") ; print ; exit }')
        if [ -z "$fp" ] ; then
            echo "Error: this node holds no Advisor identity; enrol first" >&2
            return 1
        fi
    fi
    FP="$fp" python3 -c '
import os
fp = os.environ["FP"].strip()
body = fp[len("SHA256:"):] if fp.startswith("SHA256:") else fp
print("Fingerprint: " + fp)
groups = [body[i:i+4] for i in range(0, len(body), 4)]
print("  " + "  ".join("%d %s" % (n + 1, g) for n, g in enumerate(groups)))
'
}

# advisor_url
#
# The Advisor this node enrolled with. Nodes enrolled before the URL was
# recorded reach the same host the tunnel dials, on the default HTTPS port.
advisor_url()
{
    if [ -r "$ADVISOR_URL_FILE" ] ; then
        cat "$ADVISOR_URL_FILE"
        return 0
    fi
    local host
    host=$(cut -d: -f1 "$ADVISOR_IDENTITY_DIR/server" 2>/dev/null)
    [ -n "$host" ] || return 1
    echo "https://$host"
}

# advisor_installed_version -- the agent binary on this node, or nothing.
advisor_installed_version()
{
    [ -x /usr/local/bin/cube-advisor-agent ] || return 1
    /usr/local/bin/cube-advisor-agent version 2>/dev/null | awk '{ print $2 ; exit }'
}

# advisor_update_notice
#
# One line when the Advisor's current release is newer than what runs here.
# Read by `advisor status` and the health check; changes nothing.
advisor_update_notice()
{
    local installed current
    installed=$(advisor_installed_version) || return 0
    current=$(cat "$ADVISOR_CURRENT_RELEASE_FILE" 2>/dev/null)
    [ -n "$current" ] && [ "$current" != "$installed" ] || return 0
    echo "A newer Advisor agent is available: $current (this node runs $installed). Run 'advisor upgrade' to install it."
}

# advisor_upgrade [force]
#
# Installs the Advisor's current release on every enrolled node: each fetches
# over its own identity on the tunnel port (no token, same fingerprint),
# verifies against the image's key, installs, restarts.
advisor_upgrade()
{
    local force=${1:-} node rc=0 any=0

    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node stat "$ADVISOR_AGENT_CERT" >/dev/null 2>&1 || continue
        any=1
        echo "== $node"
        remote_run $node "$HEX_SDK advisor_upgrade_node $force" 2>&1 | sed 's/^/   /' || rc=1
    done
    if [ $any -eq 0 ] ; then
        echo "Error: no node of this cluster is enrolled; run 'advisor enroll' first" >&2
        return 1
    fi
    return $rc
}

# advisor_upgrade_node [force] -- this node only; advisor_upgrade fans it out.
advisor_upgrade_node()
{
    local force=${1:-} base installed current arch artifact tmp out ca

    if [ ! -r "$ADVISOR_AGENT_CERT" ] || [ ! -r "$ADVISOR_AGENT_KEY" ] ; then
        echo "Error: this node is not enrolled; run 'advisor enroll' first" >&2
        return 1
    fi
    # The tunnel address: the listener that verifies our certificate, whose
    # own certificate is signed by the enrolment CA the agent pinned at enrol.
    base="https://$(cat "$ADVISOR_IDENTITY_DIR/server" 2>/dev/null)"
    ca="$ADVISOR_IDENTITY_DIR/enrollment-ca.crt"
    [ "$base" != "https://" ] && [ -r "$ca" ] || {
        echo "Error: this node has no tunnel address or enrolment CA on record; re-enrol" >&2
        return 1
    }
    installed=$(advisor_installed_version)

    out=$(_advisor_curl -fsS --max-time 30 --cacert "$ca" --cert "$ADVISOR_AGENT_CERT" --key "$ADVISOR_AGENT_KEY" \
            "$base/api/v1/releases/current") || {
        echo "Error: the Advisor at $base did not name a current release" >&2
        return 1
    }
    current=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("version",""))')
    if [ -z "$current" ] ; then
        echo "Error: the Advisor named no release" >&2
        return 1
    fi
    if [ "$current" = "$installed" ] && [ "$force" != force ] ; then
        echo "Already current: $installed"
        return 0
    fi

    arch=$(advisor_agent_arch) || return 1
    artifact="cube-advisor-agent_linux_$arch"
    tmp=$(mktemp -d /run/advisor-release.XXXXXX) || return 1
    trap 'rm -rf "$tmp"' RETURN

    local f
    for f in "$ADVISOR_MANIFEST_NAME" "$ADVISOR_SIGNATURE_NAME" "$ADVISOR_MLDSA_SIGNATURE_NAME" "$artifact" ; do
        _advisor_curl -fsS --max-time 120 --cacert "$ca" --cert "$ADVISOR_AGENT_CERT" --key "$ADVISOR_AGENT_KEY" \
             -o "$tmp/$f" "$base/api/v1/releases/$current/$f" || {
            echo "Error: cannot fetch $f for $current from $base" >&2
            return 1
        }
    done

    # Verification before anything is installed or executed, as at enrol.
    advisor_install_release "$tmp" "$artifact" /usr/local/bin/cube-advisor-agent || return 1
    advisor_agent_service_start
    echo "Upgraded the Advisor agent: ${installed:-none} -> $current"
}

# _advisor_cert_epoch <cert> -- the certificate's notBefore, seconds since the epoch.
_advisor_cert_epoch()
{
    local nb
    nb=$(openssl x509 -noout -startdate -in "$1" 2>/dev/null | cut -d= -f2)
    [ -n "$nb" ] && date -d "$nb" +%s 2>/dev/null || echo 0
}

# advisor_identity_check -- this node only; advisor_enroll_peers asks each peer.
#
# Asks the Advisor about this node's identity. Prints one of:
#   none                no identity on this node
#   live                the Advisor accepts it
#   refused <epoch>     refused (revoked, rejected or not yet verified), with
#                       the certificate's notBefore
#   unknown             the Advisor could not be asked
advisor_identity_check()
{
    local base ca code

    if [ ! -r "$ADVISOR_AGENT_CERT" ] || [ ! -r "$ADVISOR_AGENT_KEY" ] ; then
        echo none
        return 0
    fi
    base="https://$(cat "$ADVISOR_IDENTITY_DIR/server" 2>/dev/null)"
    ca="$ADVISOR_IDENTITY_DIR/enrollment-ca.crt"
    if [ "$base" = "https://" ] || [ ! -r "$ca" ] ; then
        echo unknown
        return 0
    fi
    # The same gate the tunnel uses: refused if revoked or unverified.
    code=$(_advisor_curl -s -o /dev/null -w '%{http_code}' --max-time 20 --cacert "$ca" \
            --cert "$ADVISOR_AGENT_CERT" --key "$ADVISOR_AGENT_KEY" \
            "$base/api/v1/releases/current" 2>/dev/null)
    case $code in
        2??) echo live ;;
        401|403) echo "refused $(_advisor_cert_epoch "$ADVISOR_AGENT_CERT")" ;;
        *) echo unknown ;;
    esac
}

# _advisor_node_token <base> <ca> <console>
#
# One node token for one peer: the Advisor spends it on redemption.
_advisor_node_token()
{
    local base=$1 ca=$2 console=$3 body rc

    body=$(mktemp) || return 1
    _advisor_fetch "$body" "this node's identity" --max-time 30 --cacert "$ca" \
        --cert "$ADVISOR_AGENT_CERT" --key "$ADVISOR_AGENT_KEY" \
        -H 'Content-Type: application/json' -d "{\"console_access\":$console}" \
        "$base/api/v1/node-tokens"
    rc=$?
    if [ $rc -eq 0 ] ; then
        python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])' < "$body" 2>/dev/null || {
            echo "Error: the Advisor sent no node token" >&2
            rc=1
        }
    fi
    rm -f "$body"
    return $rc
}

# advisor_enroll_peers [force]
#
# From an enrolled node: enrol every other control node that has no usable
# identity, each with its own node token. A peer the Advisor refuses whose
# identity is older than this node's is left from a revoked enrolment and is
# replaced; a newer one awaits verification and is left alone. force: every
# other control node. Each peer prints its own fingerprint to verify; console
# access follows this node.
advisor_enroll_peers()
{
    local force=${1:-} base ca console=false tok node state own peer nforce i rc=0
    local todo=() skipped=() stale=() waiting=() unknown=() failed=()
    local -A replace=()

    if [ ! -r "$ADVISOR_AGENT_CERT" ] || [ ! -r "$ADVISOR_AGENT_KEY" ] ; then
        echo "Error: this node is not enrolled; paste a token from the Advisor to enrol it first" >&2
        return 1
    fi
    own=$(_advisor_cert_epoch "$ADVISOR_AGENT_CERT")
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        [ "$node" = "$HOSTNAME" ] && continue
        # advisor_enroll refuses non-control nodes.
        if ! remote_run "$node" "$HEX_SDK is_control_node" >/dev/null 2>&1 ; then
            skipped+=("$node")
            continue
        fi
        # The peer reaches the Advisor the way this node does: its checks, its
        # enrolment and then its agent read the proxy file. One it has is kept.
        if [ -r "$ADVISOR_PROXY_FILE" ] && ! remote_run $node stat "$ADVISOR_PROXY_FILE" >/dev/null 2>&1 ; then
            if ! remote_run $node "umask 077 && mkdir -p $ADVISOR_IDENTITY_DIR && cat > $ADVISOR_PROXY_FILE" < "$ADVISOR_PROXY_FILE" ; then
                echo "Error: could not copy the egress proxy setting to $node" >&2
                failed+=("$node") ; rc=1 ; continue
            fi
        fi
        if [ -n "$force" ] ; then
            todo+=("$node")
            continue
        fi
        state=$(remote_run $node "$HEX_SDK advisor_identity_check" 2>/dev/null)
        case $state in
            none) todo+=("$node") ;;
            live) ;;
            "refused "*)
                peer=${state#refused }
                if [[ "$peer" =~ ^[0-9]+$ ]] && [[ "$own" =~ ^[0-9]+$ ]] && [ "$peer" -lt "$own" ] ; then
                    todo+=("$node") ; stale+=("$node") ; replace[$node]=1
                else
                    waiting+=("$node")
                fi
                ;;
            *) unknown+=("$node") ;;
        esac
    done
    [ "${#skipped[@]}" -gt 0 ] && echo "Not enrolled (not control nodes): ${skipped[*]}"
    [ "${#stale[@]}" -gt 0 ] && echo "Identity revoked by the Advisor, replacing: ${stale[*]}"
    [ "${#waiting[@]}" -gt 0 ] && echo "Awaiting verification on the Advisor's enrolment page: ${waiting[*]}"
    [ "${#unknown[@]}" -gt 0 ] && echo "Error: could not ask the Advisor about: ${unknown[*]}; left as they are" >&2
    if [ "${#todo[@]}" -eq 0 ] ; then
        [ $rc -ne 0 ] && echo "Error: enrolment did not complete on: ${failed[*]}" >&2
        [ $rc -eq 0 ] && [ "${#unknown[@]}" -eq 0 ] || return 1
        echo "Every control node of this cluster is already enrolled."
        return 0
    fi

    base="https://$(cat "$ADVISOR_IDENTITY_DIR/server" 2>/dev/null)"
    ca="$ADVISOR_IDENTITY_DIR/enrollment-ca.crt"
    [ "$base" != "https://" ] && [ -r "$ca" ] || {
        echo "Error: this node has no tunnel address or enrolment CA on record; re-enrol" >&2
        return 1
    }
    [ -r "$ADVISOR_CONSOLE_CA" ] && console=true

    echo "Enrolling ${#todo[@]} node(s): ${todo[*]}"
    for i in "${!todo[@]}" ; do
        node=${todo[$i]}
        echo "== $node"
        # A node token is single-use: one per peer.
        tok=$(_advisor_node_token "$base" "$ca" "$console") || {
            echo "Error: the Advisor issued no node token; is this node's identity verified?" >&2
            failed+=("${todo[@]:$i}") ; rc=1 ; break
        }
        # A revoked identity is still on disk: replacing it needs force.
        nforce=$force
        [ -n "${replace[$node]:-}" ] && nforce=force
        # The token goes over the cluster's own ssh on stdin: never an argument
        # or a file. remote_run drops ssh's stderr, so errors go to stdout.
        printf '%s\n' "$tok" | remote_run $node "$HEX_SDK advisor_enroll_token $nforce 2>&1" | sed 's/^/   /'
        if [ "${PIPESTATUS[1]}" -ne 0 ] ; then
            failed+=("$node") ; rc=1
        fi
    done
    if [ $rc -ne 0 ] ; then
        echo "Error: enrolment did not complete on: ${failed[*]}" >&2
        return 1
    fi
    [ "${#unknown[@]}" -gt 0 ] && return 1
    echo "Verify each new node on the Advisor's enrolment page: its fingerprint is printed above."
    return 0
}

# advisor_unenroll_node [told] -- this node only; advisor_unenroll fans it out.
#
# told: an earlier node already told the Advisor, so a refusal is expected.
#
# Tells the Advisor (best effort), stops the agent and deletes this node's
# identity and the trust it gave the Advisor. Kept: the proxy file, the web
# allowlist and the agent binary, all inert without an identity.
advisor_unenroll_node()
{
    local told=${1:-} rc=0

    # Stopped first: a running agent reconnects and writes its files back.
    # Never enabled by CubeCOS; disable covers a symlink made by hand.
    systemctl disable --now "$ADVISOR_AGENT_UNIT_NAME" >/dev/null 2>&1

    if [ -e "$ADVISOR_AGENT_CERT" ] && [ -x "$ADVISOR_AGENT_BIN" ] ; then
        # The agent reads the proxy file itself and gives up after 10s.
        timeout -k 5 15 "$ADVISOR_AGENT_BIN" unenroll >/dev/null 2>&1
        case $? in
            0) echo "Told the Advisor this cluster was cut off." ;;
            7) if [ "$told" = told ] ; then
                   echo "The Advisor already knows."
               else
                   echo "Note: the Advisor could not be told; carrying on."
               fi ;;
            *) echo "Note: this agent cannot tell the Advisor; carrying on." ;;
        esac
    fi

    # The certificate goes last: it is what marks this node as enrolled, so an
    # interrupted run is picked up again.
    if [ -d "$ADVISOR_IDENTITY_DIR" ] ; then
        find "$ADVISOR_IDENTITY_DIR" -mindepth 1 -maxdepth 1 \
            ! -name "$(basename "$ADVISOR_PROXY_FILE")" ! -name "$(basename "$ADVISOR_AGENT_CERT")" \
            -exec rm -rf {} + 2>/dev/null
    fi
    rm -f "$ADVISOR_AGENT_CERT"
    # Again, in case a health repair restarted it before the certificate went.
    if systemctl is-active --quiet "$ADVISOR_AGENT_UNIT_NAME" ; then
        systemctl stop "$ADVISOR_AGENT_UNIT_NAME" >/dev/null 2>&1
    fi
    if systemctl is-active --quiet "$ADVISOR_AGENT_UNIT_NAME" ; then
        echo "Error: could not stop $ADVISOR_AGENT_UNIT_NAME; stop it with: systemctl stop $ADVISOR_AGENT_UNIT_NAME"
        rc=1
    fi
    if [ -e "$ADVISOR_AGENT_CERT" ] || [ -e "$ADVISOR_AGENT_KEY" ] ; then
        echo "Error: could not delete this node's identity in $ADVISOR_IDENTITY_DIR"
        rc=1
    fi

    # Console logins the Advisor's SSH CA could sign.
    rm -f "$ADVISOR_CONSOLE_CA"
    if [ -e "$ADVISOR_SSHD_DROPIN" ] ; then
        rm -f "$ADVISOR_SSHD_DROPIN"
        systemctl reload sshd >/dev/null 2>&1 || \
            echo "Warning: could not reload sshd; console trust ends at its next reload"
    fi
    if [ -e "$ADVISOR_TRUST_ANCHOR" ] ; then
        rm -f "$ADVISOR_TRUST_ANCHOR"
        update-ca-trust extract >/dev/null 2>&1
    fi
    # The Advisor's console origins keystone trusted for Skyline WebSSO.
    advisor_sso_reported_set
    advisor_sso_apply >/dev/null 2>&1 || \
        echo "Warning: could not withdraw the Advisor's console origins; the next commit does"

    [ $rc -eq 0 ] && echo "Cut off from the Advisor."
    return $rc
}

# advisor_unenroll
#
# The cluster's kill switch: cuts every node off from the Advisor, whether or
# not the Advisor can be reached. Enrol again to return.
advisor_unenroll()
{
    local node out arg enrolled=0 told=0 not_told=0 nodes=() unreachable=() failed=()

    # As advisor_enroll: a cluster-level act, done from the control plane.
    if ! is_control_node ; then
        echo "Error: run 'advisor unenroll' on a control node; this node's role is ${T_cubesys_role:-unknown}" >&2
        return 1
    fi

    [ -e "$ADVISOR_AGENT_CERT" ] && enrolled=1
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        [ "$node" = "$HOSTNAME" ] && continue
        # Checked here: remote_run exits the whole run on an unreachable node.
        if ! is_sshable "$node" ; then
            unreachable+=("$node")
            continue
        fi
        nodes+=("$node")
        remote_run "$node" stat "$ADVISOR_AGENT_CERT" >/dev/null 2>&1 && enrolled=1
    done

    if [ $enrolled -eq 0 ] ; then
        if [ "${#unreachable[@]}" -eq 0 ] ; then
            echo "This cluster is not enrolled with the Advisor; nothing to do."
            return 0
        fi
        echo "No reachable node is enrolled with the Advisor."
    else
        # Every reachable node, enrolled or not: each holds the console origins.
        echo "== $HOSTNAME"
        out=$(advisor_unenroll_node "" 2>&1) || failed+=("$HOSTNAME")
        printf '%s\n' "$out" | sed 's/^/   /'
        [[ "$out" == *"carrying on."* ]] && not_told=1
        [[ "$out" == *"Told the Advisor"* ]] && told=1
        for node in "${nodes[@]}" ; do
            echo "== $node"
            # Once told, the Advisor refuses the peers: no note for that.
            arg=""
            [ $told -eq 1 ] && arg=" told"
            # remote_run drops ssh's stderr, so the peer's errors go to stdout.
            out=$(remote_run "$node" "$HEX_SDK advisor_unenroll_node$arg 2>&1") || failed+=("$node")
            printf '%s\n' "$out" | sed 's/^/   /'
            [[ "$out" == *"carrying on."* ]] && not_told=1
            [[ "$out" == *"Told the Advisor"* ]] && told=1
        done
        # Said once, only when no node told it (the peers are refused after
        # the first revoke); nothing tries again.
        [ $not_told -eq 1 ] && [ $told -eq 0 ] && echo "The Advisor could not be told. An admin can press the kill switch on Cluster settings to revoke the cluster there too."
    fi

    if [ "${#failed[@]}" -gt 0 ] ; then
        echo "Error: unenrolment did not complete on: ${failed[*]}. Fix the error shown, then run 'advisor unenroll' again on a control node." >&2
    fi
    if [ "${#unreachable[@]}" -gt 0 ] ; then
        echo "Error: could not reach: ${unreachable[*]}. Run 'advisor unenroll' again on a control node once they can be reached." >&2
    fi
    [ "${#failed[@]}" -eq 0 ] && [ "${#unreachable[@]}" -eq 0 ] || return 1
    echo "This cluster is cut off from the Advisor. Run 'advisor enroll' to return."
}

# advisor_enroll_prompt [force] -- the CLI's 'advisor enroll'.
#
# Reads the enrolment token on stdin and enrols this node; no token on an
# enrolled node enrols its peers.
advisor_enroll_prompt()
{
    local force=${1:-} token=""

    # Hidden on a terminal; piped input is read as it comes.
    if [ -t 0 ] ; then
        IFS= read -r -s -p "Enrolment token: " token
        echo >&2
    else
        IFS= read -r token
    fi
    token=${token//[[:space:]]/}
    if [ -z "$token" ] ; then
        # No token on an enrolled node: enrol the peers that have no identity
        # yet, over this node's certificate.
        if [ -r "$ADVISOR_AGENT_CERT" ] ; then
            advisor_enroll_peers "$force"
            return
        fi
        echo "An enrolment token is required. Issue one from the Advisor: Fleet -> Enrol cluster." >&2
        return 1
    fi
    case $token in
        cubeadv1.*) ;;
        *) echo "That is not an enrolment token: one starts with 'cubeadv1.' and is issued from the Advisor's Fleet -> Enrol cluster page." >&2
           return 1 ;;
    esac
    # A blank version: the Advisor's current release.
    printf '%s\n' "$token" | advisor_enroll_token ${force:+"$force"}
}

advisor_enroll_token()
{
    local version="" force="" a dir

    # In any order: hex_sdk drops an empty argument.
    for a in "$@" ; do
        case $a in
            force) force=force ;;
            ?*) version=$a ;;
        esac
    done
    _advisor_token_sweep
    # The token's url, CA and console flag land here; its secret never does.
    dir=$(mktemp -d "$ADVISOR_TOKEN_DIR_PREFIX.XXXXXX") || return 1
    # A subshell owns the folder: its traps leave the caller's and
    # advisor_enroll's RETURN trap alone. A signal, or a write to a dropped
    # ssh (PIPE), exits it, and EXIT removes the folder.
    (
        trap 'rm -rf "$dir"' EXIT
        trap 'exit 129' HUP
        trap 'exit 130' INT
        trap 'exit 141' PIPE
        trap 'exit 143' TERM
        echo "$BASHPID" > "$dir/owner"
        _advisor_enroll_token_in "$dir" "$version" "$force"
    )
}

# _advisor_token_sweep -- removes the folders of enrols no longer running.
#
# SIGKILL skips advisor_enroll_token's traps. A folder whose owner is gone is
# removed; one with no owner yet (just made, or an older build's) after 60 min.
_advisor_token_sweep()
{
    local d pid

    for d in "$ADVISOR_TOKEN_DIR_PREFIX".* ; do
        [ -d "$d" ] || continue
        pid=$(cat "$d/owner" 2>/dev/null)
        if [[ $pid =~ ^[0-9]+$ ]] ; then
            [ -d "/proc/$pid" ] && continue
        else
            [ -n "$(find "$d" -maxdepth 0 -mmin +60)" ] || continue
        fi
        rm -rf "$d"
    done
    return 0
}

# _advisor_enroll_token_in <dir> <version> <force> -- the token on stdin.
_advisor_enroll_token_in()
{
    local dir=$1 version=$2 force=$3 secret rc

    if ! secret=$(_advisor_token_decode "$dir") || [ -z "$secret" ] ; then
        echo "Error: that does not look like an Advisor enrolment token" >&2
        return 1
    fi

    local server ca_file=""
    server=$(cat "$dir/url")
    [ -r "$dir/ca" ] && ca_file="$dir/ca"

    # The token names the service, not the agent: which build pairs with the
    # service changes after the token is issued, so the service is asked.
    # Nothing is written or trusted until advisor_enroll has checked the token.
    if [ -z "$version" ] ; then
        version=$(printf '%s\n' "$secret" | advisor_current_release "$server" "$ca_file")
        rc=$?
        if [ $rc -ne 0 ] ; then
            # 4/5: the refusal or the outage is already printed.
            [ $rc -eq 1 ] && echo "Error: the Advisor did not name an agent release; pass a version explicitly" >&2
            echo "Nothing was changed on this node." >&2
            return $rc
        fi
        echo "Advisor's current agent release: $version"
    fi

    # Kept to read the agent's console line; it holds no secret.
    printf '%s\n' "$secret" | advisor_enroll "$server" "$version" "$ca_file" "$force" | tee "$dir/enrol.out"
    rc=${PIPESTATUS[1]}
    [ $rc -eq 0 ] || return $rc

    # The Advisor decides console access at enrolment, not the token: a
    # connected cluster keeps its choice (ENROL-R7c). The agent reports a
    # refusal and writes the console CA only when it is granted.
    local denied="Console access: not granted by the Advisor for this cluster"
    if grep -q "^Console access: not granted" "$dir/enrol.out" ; then
        grep -qxF "$denied" "$dir/enrol.out" || echo "$denied"
    elif [ -r "$ADVISOR_IDENTITY_DIR/console-ca.pub" ] ; then
        advisor_console_trust "$ADVISOR_IDENTITY_DIR/console-ca.pub" || \
            echo "Warning: console access was granted but this node could not trust the Advisor's console CA; see the journal, then re-run enroll" >&2
        echo "console access: enabled for this cluster"
    elif [ "$(cat "$dir/console")" = true ] ; then
        echo "Warning: console access was asked for but the Advisor sent no console CA, so this node does not trust console logins; check console access on the Advisor's cluster settings, then re-run enroll" >&2
    else
        echo "$denied"
    fi
}

advisor_enroll()
{
    local server=$1 version=$2 ca_file=${3:-} force=${4:-}
    local arch artifact tmp rc secret

    IFS= read -r secret
    if [ -z "$server" ] || [ -z "$version" ] ; then
        echo "Error: advisor_enroll: usage <server> <version> [<ca-file>] [force], the secret on stdin" >&2
        return 1
    fi
    if [ -z "$secret" ] ; then
        echo "Error: advisor_enroll: no token secret on stdin" >&2
        return 1
    fi

    # Enrolment is a cluster-level act, and the agent's tools are the control
    # plane's: cluster check, the CLI, the cube-cos-api reads. A compute or
    # storage node can neither answer those nor speak for the cluster, so it
    # must not hold the cluster's identity.
    if ! is_control_node ; then
        echo "Error: enrol from a control node; this node's role is ${T_cubesys_role:-unknown}" >&2
        return 1
    fi

    local cluster
    cluster=$(advisor_cluster_id) || return 1
    arch=$(advisor_agent_arch) || return 1
    artifact="cube-advisor-agent_linux_$arch"

    tmp=$(mktemp -d /run/advisor-release.XXXXXX) || return 1
    # The download directory holds no secrets, but it does hold a binary that is
    # about to be trusted; do not leave it lying around either way.
    trap 'rm -rf "$tmp"' RETURN

    # The token's CA verifies the Advisor here; it is trusted only after the
    # token is checked.
    local cacert=()
    [ -n "$ca_file" ] && cacert=(--cacert "$ca_file")
    local url="$server/api/v1/releases/$version"
    local f
    for f in "$ADVISOR_MANIFEST_NAME" "$ADVISOR_SIGNATURE_NAME" "$ADVISOR_MLDSA_SIGNATURE_NAME" "$artifact" ; do
        _advisor_fetch "$tmp/$f" "the token" --max-time 120 "${cacert[@]}" \
                -H @<(printf 'Authorization: Bearer %s\n' "$secret") "$url/$f" || {
            rc=$?
            echo "Error: cannot fetch $f from $url. Nothing was changed on this node." >&2
            return $rc
        }
    done

    # Verification happens before anything is installed or executed, which is
    # the entire point of the chain: the artifact is untrusted until the image's
    # own public key says otherwise.
    advisor_verify_release "$tmp" "$artifact" || return 1
    # curl saves it 0644; it runs only after the signature check above.
    chmod 0700 "$tmp/$artifact" || return 1

    # A rebuilt Advisor signs with a new CA, leaving every identity
    # valid-looking and useless. The agent will not replace one unasked, so
    # forcing stays the operator's word, never a retry.
    local force_arg="" proxy penv=()
    [ -n "$force" ] && force_arg="-force"
    # The agent's enrol call reads HTTPS_PROXY, not the proxy file.
    proxy=$(_advisor_proxy)
    [ -n "$proxy" ] && penv=(env "HTTPS_PROXY=$proxy")

    # The token is checked by the downloaded agent before anything on this
    # node changes (ENROL-R2c). 2: the agent predates -check; 8: the Advisor
    # does; either way enrolment goes on as before.
    local cenv=(env)
    [ -n "$proxy" ] && cenv+=("HTTPS_PROXY=$proxy")
    [ -n "$ca_file" ] && cenv+=("SSL_CERT_FILE=$ca_file")
    printf '%s\n' "$secret" | "${cenv[@]}" "$tmp/$artifact" enroll -check \
        -server "$server" -token-stdin -cluster "$cluster" $force_arg
    rc=$?
    case $rc in
        0|2|8) ;;
        3) echo "This node is already enrolled. Nothing was changed on this node." >&2
           echo "If the Advisor was rebuilt, this node's identity was signed by a CA that no longer exists; re-run with the force argument to replace it." >&2
           return $rc ;;
        4) echo "Nothing was changed on this node." >&2 ; return $rc ;;
        5) echo "The Advisor service was unreachable from this node. Nothing was changed on this node." >&2 ; return $rc ;;
        *) echo "Error: the enrolment token could not be checked (exit $rc). Nothing was changed on this node." >&2 ; return $rc ;;
    esac

    _advisor_write_file "$ADVISOR_URL_FILE" "$server" || return 1
    advisor_trust_ca "$ca_file" || return 1
    advisor_install_release "$tmp" "$artifact" /usr/local/bin/cube-advisor-agent || return 1

    printf '%s\n' "$secret" | "${penv[@]}" /usr/local/bin/cube-advisor-agent enroll \
        -server "$server" -token-stdin -cluster "$cluster" $force_arg
    rc=$?
    case $rc in
        0)
            # What the operator reads to the Advisor's screen, in the groups it shows.
            advisor_fingerprint
            advisor_agent_service_start
            advisor_targets_init || echo "Warning: could not seed $ADVISOR_TARGETS_FILE; add the cube-cos target by hand" >&2
            # Carries a report this node already has (a re-enrolment). A first
            # enrolment has none -- the Advisor tells only an agent it admits,
            # and admission waits for the fingerprint to be verified;
            # health_advisor_check picks that one up.
            advisor_sso_report_apply || \
                echo "Warning: could not apply the Advisor's console origins; run 'hex_cli -c advisor sso_origins' to check" >&2
            # CMP may already be installed; if so its ingress is reachable
            # from the moment this cluster enrols. Same module, called
            # directly (only cross-module calls route through $HEX_SDK).
            advisor_targets_discover
            ;;
        3) echo "This node is already enrolled; nothing was changed." >&2
           echo "If the Advisor was rebuilt, this node's identity was signed by a CA that no longer exists; re-run with the force argument to replace it." >&2 ;;
        4) echo "The pairing token was refused -- ask for a fresh one." >&2 ;;
        5) echo "The Advisor service was unreachable from this node." >&2 ;;
        *) echo "Error: enrolment failed (exit $rc)" >&2 ;;
    esac
    return $rc
}
