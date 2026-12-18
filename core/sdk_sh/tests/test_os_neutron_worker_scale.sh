#!/bin/bash
#
# os_neutron_worker_scale: neutron-server is a uWSGI master whose children are the API
# workers. One of them at 90% CPU or more adds a worker, in neutron.conf's api_workers
# and the uWSGI ini's processes, up to half the host's CPUs (#2372).
#
#   Run: bash test_os_neutron_worker_scale.sh
#
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_os.sh
sed -n '/^os_neutron_worker_scale()/,/^}/p' $SRC | sed -e "s#/etc/neutron/#$T/#g" -e "s#/proc/cpuinfo#$T/cpuinfo#g" > $T/fn.sh
source $T/fn.sh
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-46s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-46s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

is_control_node() { return 0; }
# the function halves the CPU count through bc, which a build container may lack
bc() { local e; read -r e; echo $((e)); }
# MainPID of neutron-server, and a restart recorded instead of run
systemctl() {
    case "$*" in
        "show -p MainPID --value neutron-server") cat $T/mainpid ;;
        "restart neutron-server") echo restarted >> $T/restarts ;;
    esac
}
# the master's children, and each one's CPU
pgrep() { [ "$1" = "-P" ] && [ "$2" = "$(cat $T/mainpid)" ] && echo "101 102"; }
ps() { case "$*" in *"-p 101"*) cat $T/cpu101 ;; *"-p 102"*) echo 3.0 ;; esac; }

setup() { # api_workers cpu-of-worker-101 mainpid
    printf '[DEFAULT]\napi_workers = %s\n' $1 > $T/neutron.conf
    printf '[uwsgi]\nprocesses = %s\nlazy-apps = true\n' $1 > $T/neutron-api-uwsgi.ini
    echo $2 > $T/cpu101
    echo $3 > $T/mainpid
    : > $T/restarts
}
for i in 0 1 2 3 4 5 6 7 ; do echo "processor	: $i" ; done > $T/cpuinfo   # 8 CPUs, so at most 4

state() { echo "$(grep ^api_workers $T/neutron.conf | tr -d ' ') $(grep ^processes $T/neutron-api-uwsgi.ini | tr -d ' ') $(wc -l < $T/restarts | tr -d ' ')"; }

setup 2 95.0 4242 ; os_neutron_worker_scale
chk "busy worker: one more, both files, restart"  "$(state)" "api_workers=3 processes=3 1"

setup 2 40.0 4242 ; os_neutron_worker_scale
chk "no busy worker: unchanged"                    "$(state)" "api_workers=2 processes=2 0"

setup 2 95.0 0 ; os_neutron_worker_scale
chk "neutron-server not running: unchanged"        "$(state)" "api_workers=2 processes=2 0"

setup 5 95.0 4242 ; os_neutron_worker_scale
chk "already past half the CPUs: unchanged"        "$(state)" "api_workers=5 processes=5 0"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
