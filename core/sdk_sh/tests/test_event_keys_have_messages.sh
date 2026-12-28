#!/bin/bash
#
# Every event key raised through hex (HexLogEvent in the modules, hex_log_event -e in the
# shell) has a message in logstash's dictionary, and the translate has a fallback (#1967).
# hex-event-mapper fills [event][message] only from the dictionary, so a missing key showed
# the literal %{[event][message]} in the Events page, the records and the alert mail.
#
#   Run: bash test_event_keys_have_messages.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE="$DIR/../.."
DICT="$CORE/elk/logstash/eventdb/event-key-to-msg.yml"
MAPPER="$CORE/elk/logstash/conf.d/hex-event-mapper.conf.in"

pass=0 fail=0

# every text file: keys are raised from extension-less scripts too (bootstrap_cube_config)
raised=$(grep -rhoEI --exclude-dir=images --exclude-dir=tests \
        '(HexLogEvent[A-Za-z]*\(\s*"[A-Z]{3}[0-9]{5}[IWEC]"|HexLogEvent[A-Za-z]*\([^;]*\?\s*"[A-Z]{3}[0-9]{5}[IWEC]"\s*:\s*"[A-Z]{3}[0-9]{5}[IWEC]"|hex_log_event[^|;]*-e +"?[A-Z]{3}[0-9]{5}[IWEC])' \
        "$CORE" | grep -oE '[A-Z]{3}[0-9]{5}[IWEC]' | sort -u)
[ -n "$raised" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: no raised keys found under $CORE"; }

for k in $raised ; do
    if grep -qE "^$k: *[^ ]" "$DICT" ; then
        pass=$((pass+1))
    else
        fail=$((fail+1)); echo "FAIL: $k is raised but has no message in $DICT"
    fi
done

grep -qE '^\s*fallback\s*=>' "$MAPPER" && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: the translate in $MAPPER has no fallback"; }

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
