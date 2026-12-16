#!/bin/bash
#
# os_s3_front_door_sync builds the S3 front door from OpenStack resources on the customer
# network, lists it in the catalogue, removes it when there is no customer network to put it
# on, and leaves it alone when the cloud cannot be read (cubecos#2508).
#
#   Run: bash test_s3_front_door_sync.sh
#
set -u
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_os.sh
block="$(awk '/^# The S3 front door: one address/ {f=1} /^os_heat_service_clean\(\)/ {exit} f{print}' "$SRC")"
[ -n "$block" ] || { echo "FAIL: the s3 front door block not found in $SRC"; exit 1; }
eval "$block"

pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-62s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-62s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

log_info(){ : ; }
log_warning(){ : ; }
log_error(){ echo "$1" >> $T/errors ; }
sleep(){ : ; }
HEX_SDK=hex_sdk_stub
hex_sdk_stub(){ echo "hex_sdk $*" >> $T/calls ; }

# The cloud the stub answers for. EXTERNAL lists "id cidr default" per external network.
EXTERNAL="" BUILT_ON="" FREE_FIPS="[]" SERVICES="" ENDPOINTS="" FAILING=""
openstack_stub(){
    echo "$*" >> $T/calls
    if [ -n "$FAILING" ] && [[ "$*" == $FAILING ]] ; then
        return 1
    fi
    case "$*" in
        "network list --external -f value -c ID")
            echo "$EXTERNAL" | awk 'NF {print $1}' ;;
        "subnet list --network "*" -f value -c Subnet")
            echo "$EXTERNAL" | awk -v net="$4" '$1 == net {print $2}' ;;
        "network show "*" -f value -c is_default")
            echo "$EXTERNAL" | awk -v net="$3" '$1 == net {print $3}' ;;
        "project list --domain default --tags cube-s3-front-door -f value -c ID")
            [ -n "$BUILT_ON" ] && echo proj-1 ;;
        "router list --project proj-1 --name s3fd-customer -f value -c ID")
            [ -n "$BUILT_ON" ] && echo rtr-built ;;
        "router show rtr-built -f json")
            echo "{\"external_gateway_info\":{\"network_id\":\"$BUILT_ON\"}}" ;;
        "router show "*" -f json")
            echo "{}" ;;
        "router create "*)
            echo "rtr-$5" ;;
        "project create "*) echo proj-1 ;;
        "network create "*) echo net-1 ;;
        "subnet create "*) echo sub-1 ;;
        "port create "*) echo hop-1 ;;
        "loadbalancer create "*) echo lb-1 ;;
        "loadbalancer show lb-1 -f value -c provisioning_status") echo ACTIVE ;;
        "loadbalancer show lb-1 -f value -c vip_port_id") echo vip-port ;;
        "loadbalancer listener create "*) echo lis-1 ;;
        "loadbalancer pool create "*) echo pool-1 ;;
        "loadbalancer member list pool-1 -f json") echo "[]" ;;
        "floating ip list --project proj-1 --network "*" -f json") echo "$FREE_FIPS" ;;
        "floating ip create "*) echo 172.16.9.9 ;;
        "service list -f value -c ID -c Type")
            echo "svc-s3 s3"
            [ -n "$SERVICES" ] && echo "$SERVICES" ;;
        "service create "*) echo svc-1 ;;
        "endpoint list --service "*" -f json")
            echo "$ENDPOINTS" | awk 'NF {printf "%s{\"ID\":\"%s\",\"Region\":\"%s\",\"Interface\":\"%s\"}", (n++ ? "," : "["), $1, $2, $3} END {print (n ? "]" : "[]")}' ;;
        "endpoint list --service "*" -f value -c ID")
            echo "$ENDPOINTS" | awk 'NF {print $1}' ;;
    esac
    return 0
}
OPENSTACK=openstack_stub

sync(){ # external, built on, then the sync's arguments
    EXTERNAL=$1 BUILT_ON=$2
    rm -f $T/calls $T/errors
    touch $T/calls
    shift 2
    os_s3_front_door_sync "$@"
    echo $? > $T/rc
    FREE_FIPS="[]" SERVICES="" ENDPOINTS="" FAILING=""
}
called(){ grep -c -- "$1" $T/calls ; }
created(){ grep -c -E '^(project|network|subnet|router|port|loadbalancer( listener| pool| member)?|floating ip) create' $T/calls ; }

ONE_CUSTOMER="mgmt 10.32.0.0/16 False
cust 172.16.0.0/16 False"
TWO_CUSTOMERS="mgmt 10.32.0.0/16 False
cust-a 172.16.0.0/16 False
cust-b 172.18.0.0/16 False"

sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "one customer network: sync succeeds" "$(cat $T/rc)" 0
chk "one customer network: project looked up by its tag" "$(called 'project list --domain default --tags cube-s3-front-door')" 1
chk "one customer network: project made with its tag" "$(called 'project create --domain default --description S3 front door --tag cube-s3-front-door')" 1
chk "one customer network: router on the customer network" "$(called 'router set --external-gateway cust rtr-s3fd-customer')" 1
chk "one customer network: router on the management network" "$(called 'router set --external-gateway mgmt rtr-s3fd-mgmt')" 1
chk "one customer network: host route to the range holding S3" "$(called 'host-route destination=10.32.0.0/16,gateway=100.127.254.254')" 1
chk "one customer network: hop address kept out of the pool" "$(called 'allocation-pool start=100.127.254.2,end=100.127.254.253')" 1
chk "one customer network: listener on the S3 port only" "$(grep -c 'listener create' $T/calls)/$(called '--protocol-port 8888 lb-1')" 1/1
chk "one customer network: S3 is the member" "$(called 'member create --name s3 --address 10.32.41.1 --protocol-port 8888 pool-1')" 1
chk "one customer network: floating ip from the customer network" "$(called 'floating ip create --project proj-1 --port vip-port cust')" 1
chk "one customer network: catalogue lists the front door" "$(called 'endpoint create --region RegionOne s3-front-door public http://172.16.9.9:8888')" 1
chk "one customer network: nothing removed" "$(called 'os_purge_project')" 0

sync "mgmt 10.32.0.0/16 False" "" 10.32.41.1 RegionOne
chk "only the management network: sync succeeds" "$(cat $T/rc)" 0
chk "only the management network: nothing built" "$(created)" 0

sync "$TWO_CUSTOMERS" "" 10.32.41.1 RegionOne
chk "two customer networks, none default: nothing built" "$(created)" 0

sync "$(echo "$TWO_CUSTOMERS" | sed 's/^\(cust-b .*\) False/\1 True/')" "" 10.32.41.1 RegionOne
chk "two customer networks, one default: built on the default" "$(called 'router set --external-gateway cust-b')" 1

sync "$TWO_CUSTOMERS" "cust-a" 10.32.41.1 RegionOne
chk "a second customer network appears, none default: door kept" "$(called 'os_purge_project')" 0
chk "a second customer network appears, none default: still listed" "$(called 'endpoint create --region RegionOne s3-front-door public')" 1

sync "$ONE_CUSTOMER" "old-cust" 10.32.41.1 RegionOne
chk "built on another customer network: removed first" "$(called 'hex_sdk os_purge_project -y proj-1')" 1
chk "built on another customer network: built on the current one" "$(called 'router set --external-gateway cust ')" 1

sync "mgmt 10.32.0.0/16 False
cust 100.127.254.128/25 False" "" 10.32.41.1 RegionOne
chk "a customer range inside the door's range: sync fails" "$(cat $T/rc)" 1
chk "a customer range inside the door's range: error logged" "$(grep -c 'overlaps 100.127.254.128/25' $T/errors)" 1
chk "a customer range inside the door's range: nothing built" "$(created)" 0

sync "cust 172.16.0.0/16 False" "" 10.32.41.1 RegionOne
chk "S3 address on no external network: nothing built" "$(created)" 0

FAILING="network list --external*"
sync "$ONE_CUSTOMER" "cust" 10.32.41.1 RegionOne
chk "networks cannot be read: sync fails" "$(cat $T/rc)" 1
chk "networks cannot be read: catalogue left alone" "$(called 'endpoint delete')" 0
chk "networks cannot be read: door left alone" "$(called 'os_purge_project')" 0

FAILING="router show rtr-built*"
sync "$TWO_CUSTOMERS" "cust-a" 10.32.41.1 RegionOne
chk "the door's router cannot be read: sync fails" "$(cat $T/rc)" 1
chk "the door's router cannot be read: door left alone" "$(called 'os_purge_project')/$(called 'endpoint delete')" 0/0

FAILING="network show *"
sync "$TWO_CUSTOMERS" "" 10.32.41.1 RegionOne
chk "the default flag cannot be read: sync fails" "$(cat $T/rc)" 1
chk "the default flag cannot be read: nothing removed" "$(called 'os_purge_project')/$(called 'endpoint delete')" 0/0

FREE_FIPS='[{"ID":"fip-old","Floating IP Address":"172.16.9.1","Port":null}]'
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a floating ip left unattached: attached again" "$(called 'floating ip set --port vip-port fip-old')" 1
chk "a floating ip left unattached: no new one" "$(called 'floating ip create')" 0
chk "a floating ip left unattached: catalogue keeps its address" "$(called 'public http://172.16.9.1:8888')" 1

SERVICES="svc-fd s3-front-door"
ENDPOINTS="ep-keep RegionOne public
ep-old RegionTwo public
ep-dup RegionOne public"
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "catalogue entry exists: its URL is set" "$(called 'endpoint set --url http://172.16.9.9:8888 ep-keep')" 1
chk "catalogue entry exists: no second one made" "$(called 'endpoint create')" 0
chk "catalogue entry exists: other regions and copies removed" "$(called 'endpoint delete ep-old')/$(called 'endpoint delete ep-dup')" 1/1

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
