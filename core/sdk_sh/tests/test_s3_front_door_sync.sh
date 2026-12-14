#!/bin/bash
#
# os_s3_front_door_sync builds the S3 front door from OpenStack resources on the customer
# network, forwarding to each RGW, lists it in the catalogue, removes it when there is no
# customer network to put it on, and leaves it alone when the cloud cannot be read
# (cubecos#2508).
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
S3FD_LOCK=$T/lock
S3FD_FAILOVER_MARK=$T/failover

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
# SUBNET_ROUTES and MEMBERS describe a door already built; MONITOR is its health monitor.
EXTERNAL="" BUILT_ON="" FREE_FIPS="[]" SERVICES="" ENDPOINTS="" FAILING=""
SUBNET_ROUTES="" MEMBERS="[]" MONITOR="" LISTENER=""
# LB_STATUS is the state of an s3fd-lb already built; LB_LEFT lists load balancers still there.
LB_STATUS="" LB_LEFT=""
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
        "subnet list --project proj-1 --network net-1 --name s3fd-subnet -f value -c ID")
            [ -n "$SUBNET_ROUTES" ] && echo sub-1 ;;
        "network list --project proj-1 --name s3fd-net -f value -c ID")
            [ -n "$SUBNET_ROUTES" ] && echo net-1 ;;
        "subnet show sub-1 -f json")
            echo "{\"host_routes\":$SUBNET_ROUTES}" ;;
        "port create "*) echo hop-1 ;;
        "loadbalancer create "*) echo lb-1 ;;
        "loadbalancer list --project proj-1 --name s3fd-lb -f value -c id")
            [ -n "$LB_STATUS" ] && echo lb-1 ;;
        "loadbalancer list -f value -c id") echo "$LB_LEFT" ;;
        "loadbalancer show lb-1 -f value -c provisioning_status")
            if [ "$LB_STATUS" = ERROR ] && grep -q 'loadbalancer delete' $T/calls ; then echo ACTIVE ; else echo "${LB_STATUS:-ACTIVE}" ; fi ;;
        "loadbalancer show lb-1 -f value -c vip_port_id") echo vip-port ;;
        "loadbalancer listener create "*) echo lis-1 ;;
        "loadbalancer listener list --loadbalancer lb-1 --name s3fd-listener -f value -c id")
            [ -n "$LISTENER" ] && echo lis-1 ;;
        "loadbalancer listener show lis-1 -f json") echo "$LISTENER" ;;
        "loadbalancer pool create "*) echo pool-1 ;;
        "loadbalancer member list pool-1 -f json") echo "$MEMBERS" ;;
        "loadbalancer pool show pool-1 -f json")
            echo "{\"healthmonitor_id\":${MONITOR:-null}}" ;;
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
    FREE_FIPS="[]" SERVICES="" ENDPOINTS="" FAILING="" SUBNET_ROUTES="" MEMBERS="[]" MONITOR="" LISTENER="" LB_STATUS="" LB_LEFT=""
}
called(){ grep -c -- "$1" $T/calls ; }
created(){ grep -c -E '^(project|network|subnet|router|port|loadbalancer( listener| pool| member| healthmonitor)?|floating ip) create' $T/calls ; }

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
chk "one customer network: host route to S3 alone" "$(called 'subnet create .*--host-route destination=10.32.41.1/32,gateway=100.127.254.254 s3fd-subnet')" 1
chk "one customer network: no route to the whole management range" "$(called '10.32.0.0/16,gateway')" 0
chk "one customer network: hop address kept out of the pool" "$(called 'allocation-pool start=100.127.254.2,end=100.127.254.253')" 1
chk "one customer network: listener on the S3 port only" "$(grep -c 'listener create' $T/calls)/$(called '--protocol-port 8888 .*lb-1')" 1/1
chk "one customer network: listener idles 10 minutes like haproxy-ha" "$(called 'listener create .*--timeout-client-data 600000 --timeout-member-data 600000 lb-1')" 1
chk "one customer network: a new load balancer is not failed over" "$(called 'loadbalancer failover')" 0
chk "one customer network: S3 is the member" "$(called 'member create --name s3-10.32.41.1 --address 10.32.41.1 --protocol-port 8888 pool-1')" 1
chk "one customer network: a TCP health monitor on the pool" "$(called 'healthmonitor create --name s3fd-monitor .*--type TCP pool-1')" 1
chk "one customer network: admin role given to admin of the default domain" "$(called 'role add --project proj-1 --user admin --user-domain default admin')" 1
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

THREE_RGWS=10.32.42.1,10.32.42.2,10.32.42.3
sync "$ONE_CUSTOMER" "" $THREE_RGWS RegionOne
chk "three controllers: sync succeeds" "$(cat $T/rc)" 0
chk "three controllers: each RGW is a member" "$(grep -c 'member create --name s3-10.32.42.[123] --address 10.32.42.[123] --protocol-port 8888 pool-1' $T/calls)" 3
chk "three controllers: a host route to each RGW" "$(called 'host-route destination=10.32.42.1/32,gateway=100.127.254.254 --host-route destination=10.32.42.2/32,gateway=100.127.254.254 --host-route destination=10.32.42.3/32,gateway=100.127.254.254 s3fd-subnet')" 1

MEMBERS='[{"id":"m-vip","address":"10.32.42.10"},{"id":"m-1","address":"10.32.42.1"}]'
MONITOR='"hm-1"' LB_STATUS=ACTIVE
SUBNET_ROUTES='[{"destination":"10.32.0.0/16","nexthop":"100.127.254.254"}]'
sync "$ONE_CUSTOMER" "cust" $THREE_RGWS RegionOne
chk "a door built to the VIP: the VIP member removed" "$(called 'member delete pool-1 m-vip')" 1
chk "a door built to the VIP: the RGW already there kept" "$(called 'member delete pool-1 m-1')/$(called 'address 10.32.42.1 ')" 0/0
chk "a door built to the VIP: the missing RGWs added" "$(called 'member create --name s3-10.32.42.2 ')/$(called 'member create --name s3-10.32.42.3 ')" 1/1
chk "a door built to the VIP: no second health monitor" "$(called 'healthmonitor create')" 0
chk "a door built to the VIP: its route to the range replaced" "$(called 'subnet set --no-host-route --host-route destination=10.32.42.1/32,gateway=100.127.254.254 --host-route destination=10.32.42.2/32,gateway=100.127.254.254 --host-route destination=10.32.42.3/32,gateway=100.127.254.254 sub-1')" 1
chk "a door built to the VIP: failed over so the amphora takes the routes" "$(called 'loadbalancer failover lb-1')" 1

SUBNET_ROUTES='[{"destination":"10.32.42.2/32","nexthop":"100.127.254.254"},{"destination":"10.32.42.1/32","nexthop":"100.127.254.254"},{"destination":"10.32.42.3/32","nexthop":"100.127.254.254"}]'
sync "$ONE_CUSTOMER" "cust" $THREE_RGWS RegionOne
chk "routes already right, in another order: left alone" "$(called 'subnet set')/$(called 'loadbalancer failover')" 0/0

LISTENER='{"timeout_client_data":50000,"timeout_member_data":50000}'
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a listener with Octavia's 50 s default: set to 10 minutes" "$(called 'listener set --timeout-client-data 600000 --timeout-member-data 600000 lis-1')" 1
chk "a listener with Octavia's 50 s default: not made again" "$(called 'listener create')" 0

LISTENER='{"timeout_client_data":600000,"timeout_member_data":600000}'
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a listener already at 10 minutes: left alone" "$(called 'listener set')" 0

sync "mgmt 10.32.42.0/24 False
other 10.33.0.0/16 False
cust 172.16.0.0/16 False" "" 10.32.42.1,10.33.0.5 RegionOne
chk "RGWs on two networks: nothing built" "$(created)" 0

FAILING="role add *"
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "admin role cannot be given: sync fails" "$(cat $T/rc)" 1
chk "admin role cannot be given: error logged" "$(grep -c 'cannot be given the admin role' $T/errors)" 1

exec 8>$T/lock
flock -n 8
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "another sync running: returns at once" "$(cat $T/rc)" 0
chk "another sync running: the cloud untouched" "$(wc -l < $T/calls | tr -d ' ')" 0
exec 8>&-

SUBNET_ROUTES='[{"destination":"10.32.0.0/16","nexthop":"100.127.254.254"}]'
FAILING="router add subnet *" LB_STATUS=ACTIVE
sync "$ONE_CUSTOMER" "cust" 10.32.41.1 RegionOne
chk "routes changed, then the sync stops: sync fails" "$(cat $T/rc)" 1
chk "routes changed, then the sync stops: failover still owed" "$([ -f $T/failover ] && echo owed)" owed
SUBNET_ROUTES='[{"destination":"10.32.41.1/32","nexthop":"100.127.254.254"}]' LB_STATUS=ACTIVE
sync "$ONE_CUSTOMER" "cust" 10.32.41.1 RegionOne
chk "the next sync, routes already right: fails over the owed time" "$(called 'loadbalancer failover lb-1')" 1
chk "the next sync, routes already right: nothing owed after" "$([ -f $T/failover ] && echo owed)" ""

LB_STATUS=ERROR LB_LEFT=lb-1
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a load balancer in ERROR that never goes: sync fails" "$(cat $T/rc)" 1
chk "a load balancer in ERROR that never goes: no second one made" "$(called 'loadbalancer create')" 0

LB_STATUS=ERROR FAILING="loadbalancer list -f value -c id"
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a load balancer in ERROR, its deletion unconfirmed: sync fails" "$(cat $T/rc)" 1
chk "a load balancer in ERROR, its deletion unconfirmed: no second one made" "$(called 'loadbalancer create')" 0

LB_STATUS=ERROR
sync "$ONE_CUSTOMER" "" 10.32.41.1 RegionOne
chk "a load balancer in ERROR, gone after delete: made again" "$(called 'loadbalancer delete --cascade lb-1')/$(called 'loadbalancer create')" 1/1
chk "a load balancer made again: no failover, it takes the routes when made" "$(called 'loadbalancer failover')" 0

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
