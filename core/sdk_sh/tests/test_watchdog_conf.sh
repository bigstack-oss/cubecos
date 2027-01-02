#!/bin/bash
#
# Guard for the systemd watchdog drop-in (#2595): the hardware watchdog covers the last
# phase of a reboot only. RuntimeWatchdogSec hard-reset nodes while they booted.
# Run: bash test_...sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE="$DIR/../.."
CONF="$CORE/main/cube-watchdog.conf"
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
val(){ awk -F= -v k="$1" '/^\[/{s=$0} s=="[Manager]" && $1==k{v=$2} END{print v}' "$CONF"; }

chk "runtime watchdog is off, explicitly" "$(val RuntimeWatchdogSec)" "off"
chk "reboot watchdog stays at 2min" "$(val RebootWatchdogSec)" "2min"
chk "image installs the drop-in" "$(grep -c 'cube-watchdog.conf ./etc/systemd/system.conf.d$' "$CORE/main/cube.mk")" "1"
chk "nothing else sets the runtime watchdog" \
    "$(grep -rlE 'RuntimeWatchdog(Sec|USec)|systemd\.watchdog' "$CORE" --include='*.conf' --include='*.mk' --include='*.cpp' --include='*.sh' --include='Makefile' --include=proj_functions | grep -v -e /tests/ -e '/main/cube-watchdog.conf$' | wc -l)" "0"
chk "no upgrade carries the old slot's drop-in over" "$(grep -rhE '^CONFIG_MIGRATE' "$CORE/modules" | grep -cE '"/etc/systemd(/system\.conf\.d.*)?"')" "0"

echo "pass=$pass fail=$fail"; [ $fail -eq 0 ]
