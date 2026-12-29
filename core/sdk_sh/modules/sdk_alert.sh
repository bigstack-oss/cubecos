# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

ALERT_RESP_EXEC_RUNNER_NAMESPACE="resp-runner"
RESERVED_TRIGGER_ADMIN="admin-notify"
RESERVED_TRIGGER_INSTANCE="instance-notify"

# The level a VM rule of cube-alerts.yml fires at: the first "used > N" of its expression.
_alert_vm_threshold()
{
    yq ".groups[].rules[] | select(.alert == \"$1\") | .expr" $ALERT_RULES 2>/dev/null \
        | grep -oE 'used > [0-9]+' | head -n 1 | awk '{print $3}'
}

alert_vm_event_list()
{
    local cpu_crit=$(_alert_vm_threshold CPU00006C)
    local cpu_warn=$(_alert_vm_threshold CPU00005W)
    local mem_crit=$(_alert_vm_threshold MEM00006C)
    local mem_warn=$(_alert_vm_threshold MEM00005W)
    local disk_crit=$(_alert_vm_threshold DSK00006C)
    local disk_warn=$(_alert_vm_threshold DSK00005W)

    if [ -n "$VERBOSE" ] ; then
        echo "CPU00006C (VM cpu usage exceeds $cpu_crit%)"
        echo "CPU00005W (VM cpu usage exceeds $cpu_warn%)"
        echo "MEM00006C (VM memory usage exceeds $mem_crit%)"
        echo "MEM00005W (VM memory usage exceeds $mem_warn%)"
        echo "DSK00006C (VM filesystem disk usage exceeds $disk_crit%)"
        echo "DSK00005W (VM filesystem disk usage exceeds $disk_warn%)"
    else
        echo "CPU00006C"
        echo "CPU00005W"
        echo "MEM00006C"
        echo "MEM00005W"
        echo "DSK00006C"
        echo "DSK00005W"
    fi
}

_alert_run_job()
{
    local job_name="$1"
    local job_def="$2"
    local duration="60"

    if [ ! -f "$job_def" ] ; then
        return 1
    fi

    $KUBECTL apply -f "$job_def"
    for i in $(seq 1 "$duration") ; do
        local status="$($KUBECTL get job "$job_name" \
            --namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE" \
            -o=jsonpath='{.status.conditions[?(@.type=="Complete")].status}')"

        if [[ "$status" == "True" ]] ; then
            break
        fi
        sleep 1
    done

    $KUBECTL delete job "$job_name" --namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE"
}

alert_jail_run()
{
    local name="$1"
    local type="$2"
    local alert_data="$3"
    # cube-cos-api runs several responses at once, and one script can get several alerts close
    # together: each run has a Job and a ConfigMap of its own. 40 keeps the Job's name within the
    # 63 characters its pods' labels take.
    local run_name="$(echo "$name" | tr -cd 'a-zA-Z-' | cut -c 1-40)-$(openssl rand -hex 4)"

    $KUBECTL get namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE" >/dev/null 2>&1 || $KUBECTL create namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE"
    $KUBECTL create configmap "exec-$run_name.$type" --from-file="$ALERT_RESP_DIR/exec_$name.$type" --namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE"

    local job_dir=$(MakeTempDir)
    if [ "$type" == "shell" ] ; then
        cat "$ALERT_SHARE_DIR/exec_job_templates/exec_shell_job.yaml.in" \
            | yq -o=json "." \
            | jq -c --arg exec_name "exec-shell-${run_name}" '.metadata.name = $exec_name' \
            | jq -c --arg exec_configmap "exec-${run_name}.${type}" '.spec.template.spec.volumes[0].configMap.name = $exec_configmap' \
            | jq -c --arg exec_full_path "${ALERT_RESP_DIR}/exec_${name}.${type}" '.spec.template.spec.containers[0].command[1] = $exec_full_path' \
            | jq -c --arg event_data "$alert_data" '.spec.template.spec.containers[0].env[0].value = $event_data' \
            | yq -p=json -o=yaml "." > "$job_dir/job.yaml"
        _alert_run_job "exec-shell-$run_name" "$job_dir/job.yaml"
    elif [ "$type" == "bin" ] ; then
        cat "$ALERT_SHARE_DIR/exec_job_templates/exec_bin_job.yaml.in" \
            | yq -o=json "." \
            | jq -c --arg exec_name "exec-bin-${run_name}" '.metadata.name = $exec_name' \
            | jq -c --arg exec_configmap "exec-${run_name}.${type}" '.spec.template.spec.volumes[0].configMap.name = $exec_configmap' \
            | jq -c --arg exec_full_path "${ALERT_RESP_DIR}/exec_${name}.${type}" '.spec.template.spec.containers[0].command[1] = $exec_full_path' \
            | jq -c --arg event_data "$alert_data" '.spec.template.spec.containers[0].env[0].value = $event_data' \
            | yq -p=json -o=yaml "." > "$job_dir/job.yaml"
        _alert_run_job "exec-bin-$run_name" "$job_dir/job.yaml"
    fi
    RemoveTempFiles

    $KUBECTL delete configmap "exec-$run_name.$type" --namespace "$ALERT_RESP_EXEC_RUNNER_NAMESPACE"
}

alert_resp_runner()
{
    # check if stdin is empty
    if test -t 0 ; then
        return 0
    fi

    # redirect STDIN data to $alert_data
    local alert_data="$(cat)"
    if [ -z "$alert_data" ] ; then
        return 0
    fi

    local name="$1"
    local type="${2:-shell}"

    alert_jail_run "$name" "$type" "$alert_data"
}

# an empty auth predates the setting: authenticate whenever a username is set
alert_sender_email_auth()
{
    local auth=${1:-""}
    local username=${2:-""}

    if [[ "$auth" == "true" || ( "$auth" == "" && "$username" != "" ) ]] ; then
        echo true
    else
        echo false
    fi
}

alert_get_setting()
{
    # output format: {
    #   titlePrefix: "",
    #   sender: {
    #     email: {
    #       host: "",
    #       port: "",
    #       username: "",
    #       password: "",
    #       from: "",
    #       auth: false,
    #       tls: ""
    #     }
    #   },
    #   receiver: {
    #     emails: [
    #       {
    #         address: "",
    #         note: ""
    #       }
    #     ],
    #     slacks: [
    #       {
    #         url: "",
    #         username: "",
    #         description: "",
    #         workspace: "",
    #         channel: ""
    #       }
    #     ],
    #     execs: {
    #       shells: [
    #         {
    #           name: ""
    #         }
    #       ],
    #       bins: [
    #         {
    #           name: ""
    #         }
    #       ]
    #     }
    #   }
    # }

    # load the tunings into the env
    # title prefix
    source hex_tuning $SETTINGS_TXT alertmanager.setting.titlePrefix
    # sender email
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.host
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.port
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.username
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.password
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.from
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.auth
    source hex_tuning $SETTINGS_TXT alertmanager.setting.sender.email.tls
    # receiver email
    local receiver_email_count_minus_one=$(($(grep -E "alertmanager.setting.receiver.emails.[0-9]+.address" $SETTINGS_TXT | wc -l) - 1))
    for i in $(seq 0 "$receiver_email_count_minus_one") ; do
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.emails.$i.address"
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.emails.$i.note"
    done
    # receiver slack
    local receiver_slack_count_minus_one=$(($(grep -E "alertmanager.setting.receiver.slacks.[0-9]+.url" $SETTINGS_TXT | wc -l) - 1))
    for i in $(seq 0 "$receiver_slack_count_minus_one") ; do
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.slacks.$i.url"
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.slacks.$i.username"
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.slacks.$i.description"
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.slacks.$i.workspace"
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.slacks.$i.channel"
    done
    # receiver exec shell
    local receiver_exec_shell_count_minus_one=$(($(grep -E "alertmanager.setting.receiver.execs.shells.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
    for i in $(seq 0 "$receiver_exec_shell_count_minus_one") ; do
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.execs.shells.$i.name"
    done
    # receiver exec bin
    local receiver_exec_bin_count_minus_one=$(($(grep -E "alertmanager.setting.receiver.execs.bins.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
    for i in $(seq 0 "$receiver_exec_bin_count_minus_one") ; do
        source hex_tuning $SETTINGS_TXT "alertmanager.setting.receiver.execs.bins.$i.name"
    done

    # format the JSON string
    # title prefix
    local title_prefix=$T_alertmanager_setting_titlePrefix
    # sender email
    local se=$(jq -c -n \
        --arg host "$T_alertmanager_setting_sender_email_host" \
        --arg port "$T_alertmanager_setting_sender_email_port" \
        --arg username "$T_alertmanager_setting_sender_email_username" \
        --arg password "$T_alertmanager_setting_sender_email_password" \
        --arg from "$T_alertmanager_setting_sender_email_from" \
        --argjson auth "$(alert_sender_email_auth "$T_alertmanager_setting_sender_email_auth" "$T_alertmanager_setting_sender_email_username")" \
        --arg tls "$T_alertmanager_setting_sender_email_tls" \
        '{host: $host, port: $port, username: $username, password: $password, from: $from, auth: $auth, tls: $tls}')
    # receiver email
    local re_count=0
    local re="["
    for i in $(seq 0 "$receiver_email_count_minus_one") ; do
        local address_key="T_alertmanager_setting_receiver_emails_${i}_address"
        local note_key="T_alertmanager_setting_receiver_emails_${i}_note"

        if [[ "${!address_key}" == "" ]] ; then
            continue
        fi

        if [[ "$re_count" -gt 0 ]] ; then
            re+=","
        fi

        ((re_count++))
        re+=$(jq -c -n \
            --arg address "${!address_key}" \
            --arg note "${!note_key}" \
            '{address: $address, note: $note}')
    done
    re+="]"
    # receiver slack
    local rs_count=0
    local rs="["
    for i in $(seq 0 "$receiver_slack_count_minus_one") ; do
        local url_key="T_alertmanager_setting_receiver_slacks_${i}_url"
        local username_key="T_alertmanager_setting_receiver_slacks_${i}_username"
        local description_key="T_alertmanager_setting_receiver_slacks_${i}_description"
        local workspace_key="T_alertmanager_setting_receiver_slacks_${i}_workspace"
        local channel_key="T_alertmanager_setting_receiver_slacks_${i}_channel"

        if [[ "${!url_key}" == "" ]] ; then
            continue
        fi

        if [[ "$rs_count" -gt 0 ]] ; then
            rs+=","
        fi

        ((rs_count++))
        rs+=$(jq -c -n \
            --arg url "${!url_key}" \
            --arg username "${!username_key}" \
            --arg description "${!description_key}" \
            --arg workspace "${!workspace_key}" \
            --arg channel "${!channel_key}" \
            '{url: $url, username: $username, description: $description, workspace: $workspace, channel: $channel}')
    done
    rs+="]"
    # receiver exec shell
    local res_count=0
    local res="["
    for i in $(seq 0 "$receiver_exec_shell_count_minus_one") ; do
        local name_key="T_alertmanager_setting_receiver_execs_shells_${i}_name"

        if [[ "${!name_key}" == "" ]] ; then
            continue
        fi

        if [[ "$res_count" -gt 0 ]] ; then
            res+=","
        fi

        ((res_count++))
        res+=$(jq -c -n \
            --arg name "${!name_key}" \
            '{name: $name}')
    done
    res+="]"
    # receiver exec bin
    local reb_count=0
    local reb="["
    for i in $(seq 0 "$receiver_exec_bin_count_minus_one") ; do
        local name_key="T_alertmanager_setting_receiver_execs_bins_${i}_name"

        if [[ "${!name_key}" == "" ]] ; then
            continue
        fi

        if [[ "$reb_count" -gt 0 ]] ; then
            reb+=","
        fi

        ((reb_count++))
        reb+=$(jq -c -n \
            --arg name "${!name_key}" \
            '{name: $name}')
    done
    reb+="]"

    # output
    jq -c -n \
        --arg titlePrefix "$title_prefix" \
        --argjson senderEmail "$se" \
        --argjson receiverEmail "$re" \
        --argjson receiverSlack "$rs" \
        --argjson receiverExecShell "$res" \
        --argjson receiverExecBin "$reb" \
        '{titlePrefix: $titlePrefix, sender: {email: $senderEmail}, receiver: {emails: $receiverEmail, slacks: $receiverSlack, execs: {shells: $receiverExecShell, bins: $receiverExecBin}}}'
}

alert_set_setting_title_prefix()
{
    # input format: {
    #   titlePrefix: "",
    # }

    # process inputs
    local input=${1:-""}
    local title_prefix=$(echo $input | jq -r '.titlePrefix')

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    yq -i ".titlePrefix = \"$title_prefix\"" $policy_file

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_set_setting_sender_email()
{
    # input format: {
    #   host: "",
    #   port: "",
    #   username: "",
    #   password: "",
    #   from: "",
    #   auth: true|false,
    #   tls: "none"|"opportunistic"|"mandatory",
    # }
    # a missing auth is derived from the username, and a missing tls keeps the
    # policy's current value

    # process inputs
    local input=${1:-""}
    local host=$(echo $input | jq -r '.host // ""')
    local port=$(echo $input | jq -r '.port // ""')
    local username=$(echo $input | jq -r '.username // ""')
    local password=$(echo $input | jq -r '.password // ""')
    local from=$(echo $input | jq -r '.from // ""')
    local auth=$(echo $input | jq -r 'if .auth == null then "" else (.auth | tostring) end')
    local tls=$(echo $input | jq -r '.tls // ""')

    if [[ "$auth" == "" ]] ; then
        [[ "$username" != "" ]] && auth="true" || auth="false"
    fi
    if [[ "$auth" != "true" && "$auth" != "false" ]] ; then
        Error "invalid email sender auth: $auth (want true or false)"
        return 1
    fi
    if [[ "$tls" != "" && "$tls" != "none" && "$tls" != "opportunistic" && "$tls" != "mandatory" ]] ; then
        Error "invalid email sender tls: $tls (want none, opportunistic or mandatory)"
        return 1
    fi

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    yq -i ".sender.email.host = \"$host\"" $policy_file
    yq -i ".sender.email.port = \"$port\"" $policy_file
    yq -i ".sender.email.username = \"$username\"" $policy_file
    yq -i ".sender.email.password = \"$password\"" $policy_file
    yq -i ".sender.email.from = \"$from\"" $policy_file
    yq -i ".sender.email.auth = \"$auth\"" $policy_file
    if [[ "$tls" != "" ]] ; then
        yq -i ".sender.email.tls = \"$tls\"" $policy_file
    fi

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_put_setting_receiver_email()
{
    # input format: {
    #   address: "",
    #   note: "",
    # }

    # process inputs
    local input=${1:-""}
    local address=$(echo $input | jq -r '.address')
    local note=$(echo $input | jq -r '.note')

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    local receiver_email_count_minus_one=$(($(yq '.receiver.emails | length' $policy_file) - 1))
    local is_update="false"
    # update
    for i in $(seq 0 "$receiver_email_count_minus_one") ; do
        if [[ "$address" == "$(yq ".receiver.emails[$i].address" $policy_file)" ]] ; then
            yq -i ".receiver.emails[$i].address = \"$address\"" $policy_file
            yq -i ".receiver.emails[$i].note = \"$note\"" $policy_file
            is_update="true"
        fi
    done
    # add
    if [[ "$is_update" == "false" ]] ; then
        yq -i ".receiver.emails[$(($receiver_email_count_minus_one + 1))].address = \"$address\"" $policy_file
        yq -i ".receiver.emails[$(($receiver_email_count_minus_one + 1))].note = \"$note\"" $policy_file
    fi

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_put_setting_receiver_slack()
{
    # input format: {
    #   url: "",
    #   username: "",
    #   description: "",
    #   workspace: "",
    #   channel: "",
    # }

    # process inputs
    local input=${1:-""}
    local url=$(echo $input | jq -r '.url')
    local username=$(echo $input | jq -r '.username')
    local description=$(echo $input | jq -r '.description')
    local workspace=$(echo $input | jq -r '.workspace')
    local channel=$(echo $input | jq -r '.channel')

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    local receiver_slack_count_minus_one=$(($(yq '.receiver.slacks | length' $policy_file) - 1))
    local is_update="false"
    # update
    for i in $(seq 0 "$receiver_slack_count_minus_one") ; do
        if [[ "$url" == "$(yq ".receiver.slacks[$i].url" $policy_file)" ]] ; then
            yq -i ".receiver.slacks[$i].url = \"$url\"" $policy_file
            yq -i ".receiver.slacks[$i].username = \"$username\"" $policy_file
            yq -i ".receiver.slacks[$i].description = \"$description\"" $policy_file
            yq -i ".receiver.slacks[$i].workspace = \"$workspace\"" $policy_file
            yq -i ".receiver.slacks[$i].channel = \"$channel\"" $policy_file
            is_update="true"
        fi
    done
    # add
    if [[ "$is_update" == "false" ]] ; then
        yq -i ".receiver.slacks[$(($receiver_slack_count_minus_one + 1))].url = \"$url\"" $policy_file
        yq -i ".receiver.slacks[$(($receiver_slack_count_minus_one + 1))].username = \"$username\"" $policy_file
        yq -i ".receiver.slacks[$(($receiver_slack_count_minus_one + 1))].description = \"$description\"" $policy_file
        yq -i ".receiver.slacks[$(($receiver_slack_count_minus_one + 1))].workspace = \"$workspace\"" $policy_file
        yq -i ".receiver.slacks[$(($receiver_slack_count_minus_one + 1))].channel = \"$channel\"" $policy_file
    fi

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_add_update_setting_receiver_exec_shell()
{
    # the shell should be under /var/response
    # $1: file name

    # process inputs
    local name=${1:-""}
    if [[ "$name" == "" ]] ; then
        return 1
    fi
    if [ ! -f "/var/response/${name}" ] ; then
        return 1
    fi

    # prepare the environment
    cp -f "/var/response/$name" "$ALERT_RESP_DIR/exec_$name.shell"
    chmod +x "$ALERT_RESP_DIR/exec_$name.shell"
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    local receiver_exec_shell_count_minus_one=$(($(yq '.receiver.execs.shells | length' $policy_file) - 1))
    local is_update="false"
    # update
    for i in $(seq 0 "$receiver_exec_shell_count_minus_one") ; do
        if [[ "$name" == "$(yq ".receiver.execs.shells[$i].name" $policy_file)" ]] ; then
            yq -i ".receiver.execs.shells[$i].name = \"$name\"" $policy_file
            is_update="true"
        fi
    done
    # add
    if [[ "$is_update" == "false" ]] ; then
        yq -i ".receiver.execs.shells[$(($receiver_exec_shell_count_minus_one + 1))].name = \"$name\"" $policy_file
    fi

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_put_setting_receiver_exec_shell()
{
    # the shell should be under /var/response
    # input format: {
    #   name: "",
    # }

    # process inputs
    local input=${1:-""}
    local name="$(echo $input | jq -r '.name')"
    if [[ "$name" == "" ]] ; then
        return 1
    fi
    if [ ! -f "/var/response/${name}" ] ; then
        return 1
    fi

    alert_add_update_setting_receiver_exec_shell "$name"
    local ret=$?
    return $ret
}

alert_delete_setting_sender_email()
{
    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    yq -i '.sender.email.host = ""' $policy_file
    yq -i '.sender.email.port = ""' $policy_file
    yq -i '.sender.email.username = ""' $policy_file
    yq -i '.sender.email.password = ""' $policy_file
    yq -i '.sender.email.from = ""' $policy_file
    yq -i '.sender.email.auth = ""' $policy_file
    yq -i '.sender.email.tls = ""' $policy_file

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_delete_setting_receiver_email()
{
    # input format: {
    #   address: "",
    # }

    # process inputs
    local input=${1:-""}
    local address=$(echo $input | jq -r '.address')

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local setting_policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    local receiver_email_count_minus_one=$(($(yq '.receiver.emails | length' $setting_policy_file) - 1))
    for i in $(seq 0 "$receiver_email_count_minus_one") ; do
        if [[ "$address" == "$(yq ".receiver.emails[$i].address" $setting_policy_file)" ]] ; then
            yq -i "del(.receiver.emails[$i])" $setting_policy_file
        fi
    done

    # delete on cascade
    mkdir -p "$input_dir/alert_resp"
    cp -f "/etc/policies/alert_resp/alert_resp2_0.yml" "$input_dir/alert_resp/"
    local trigger_policy_file="$input_dir/alert_resp/alert_resp2_0.yml"
    local trigger_count_minus_one=$(($(yq '.triggers | length' $trigger_policy_file) - 1))
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        local email_count_minus_one=$(($(yq ".triggers[$i].responses.emails | length" $trigger_policy_file) - 1))
        for j in $(seq 0 "$email_count_minus_one") ; do
            if [[ "$address" == "$(yq ".triggers[$i].responses.emails[$j].address" $trigger_policy_file)" ]] ; then
                yq -i "del(.triggers[$i].responses.emails[$j])" $trigger_policy_file
            fi
        done
    done

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_delete_setting_receiver_slack()
{
    # input format: {
    #   url: "",
    # }

    # process inputs
    local input=${1:-""}
    local url=$(echo $input | jq -r '.url')

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_setting"
    cp -f "/etc/policies/alert_setting/alert_setting1_0.yml" "$input_dir/alert_setting/"
    local setting_policy_file="$input_dir/alert_setting/alert_setting1_0.yml"
    local receiver_slack_count_minus_one=$(($(yq '.receiver.slacks | length' $setting_policy_file) - 1))
    for i in $(seq 0 "$receiver_slack_count_minus_one") ; do
        if [[ "$url" == "$(yq ".receiver.slacks[$i].url" $setting_policy_file)" ]] ; then
            yq -i "del(.receiver.slacks[$i])" $setting_policy_file
        fi
    done

    # delete on cascade
    mkdir -p "$input_dir/alert_resp"
    cp -f "/etc/policies/alert_resp/alert_resp2_0.yml" "$input_dir/alert_resp/"
    local trigger_policy_file="$input_dir/alert_resp/alert_resp2_0.yml"
    local trigger_count_minus_one=$(($(yq '.triggers | length' $trigger_policy_file) - 1))
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        local slack_count_minus_one=$(($(yq ".triggers[$i].responses.slacks | length" $trigger_policy_file) - 1))
        for j in $(seq 0 "$slack_count_minus_one") ; do
            if [[ "$url" == "$(yq ".triggers[$i].responses.slacks[$j].url" $trigger_policy_file)" ]] ; then
                yq -i "del(.triggers[$i].responses.slacks[$j])" $trigger_policy_file
            fi
        done
    done

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_get_event_list()
{
    # output format: [
    #   {
    #     id: "",
    #     type: "",
    #     category: "",
    #     severity: "",
    #     message: ""
    #   }
    # ]

    local event_list="$ALERT_SHARE_DIR/event.yaml"
    if [ ! -f "$event_list" ] ; then
        jq -c -n "[]"
        return 1
    fi

    yq -o=json "$event_list" | jq -c ".events"
}

ALERT_SMTP_STATE=/var/lib/cube/alert_smtp_delivery
ALERT_SMTP_QUIET=1800
ALERT_SMTP_HEX_LOG_EVENT=/usr/sbin/hex_log_event
# the local Alertmanager's own metrics, and its log since the previous run
ALERT_SMTP_METRICS_CMD="curl -sf -m 10 http://127.0.0.1:9093/metrics"
ALERT_SMTP_LOG_CMD="journalctl -q -u prometheus-alertmanager --since=-10min -o cat"

# cron entry point: Alertmanager counts the alert mails it could not send
# (alertmanager_notifications_failed_total of the email integration) and logs why,
# so raise SRV00004E when that count first grows and SRV00005I after
# ALERT_SMTP_QUIET seconds without growth. Only the control that sent a mail
# counts its failure, so each control checks its own.
alert_smtp_delivery_check()
{
    local state=$ALERT_SMTP_STATE
    local metrics failed seen prev last now count err

    metrics=$($ALERT_SMTP_METRICS_CMD 2>/dev/null) || return 0
    failed=$(awk '/^alertmanager_notifications_failed_total\{/ && /integration="email"/ { s += $NF } END { printf "%d", s }' <<<"$metrics")
    now=$(date +%s)

    if [ ! -f "$state" ] ; then
        # first run: start from the current count
        mkdir -p $(dirname $state) 2>/dev/null
        printf "failed=%s\nstate=ok\nlast=0\n" "$failed" > $state
        return 0
    fi

    seen=$(awk -F= '$1=="failed"{print $2}' $state)
    prev=$(awk -F= '$1=="state"{print $2}' $state)
    last=$(awk -F= '$1=="last"{print $2}' $state)
    # a garbled state: take the current count, and restart any quiet period
    [ "$seen" -ge 0 ] 2>/dev/null || seen=$failed
    [ "$last" -ge 0 ] 2>/dev/null || last=$now
    # a restarted Alertmanager counts from 0 again
    [ "$failed" -ge "$seen" ] || seen=0
    count=$(( failed - seen ))

    if [ "$count" -gt 0 ] ; then
        last=$now
        if [ "$prev" != "failing" ] ; then
            # the last reason it logged; err= becomes a tag: keep tag-safe characters only
            err=$($ALERT_SMTP_LOG_CMD 2>/dev/null | grep 'integration=email' | grep ' err=' | tail -n 1 | sed -n 's/.* err="\(.*\)"$/\1/p; t; s/.* err=\([^ ]*\).*/\1/p')
            err=$(echo -n "${err:-unknown}" | tr -c 'A-Za-z0-9._:@/-' '_' | tr -s '_' | cut -c 1-120)
            $ALERT_SMTP_HEX_LOG_EVENT -e SRV00004E "interface=system,host=$HOSTNAME,category=service,service=smtp,action=delivery_failed,errors=$count,error=$err"
            prev=failing
        fi
    elif [ "$prev" = "failing" ] && [ $(( now - last )) -ge $ALERT_SMTP_QUIET ] ; then
        $ALERT_SMTP_HEX_LOG_EVENT -e SRV00005I "interface=system,host=$HOSTNAME,category=service,service=smtp,action=delivery_recovered,quiet_seconds=$(( now - last ))"
        prev=ok
    fi

    printf "failed=%s\nstate=%s\nlast=%s\n" "$failed" "${prev:-ok}" "$last" > $state
}

alert_get_trigger()
{
    # output format: [
    #   {
    #     name: "",
    #     enabled: true,
    #     topic: "",
    #     match: "",
    #     description: "",
    #     emails: [
    #       {
    #         address: ""
    #       }
    #     ],
    #     slacks: [
    #       {
    #         url: ""
    #       }
    #     ],
    #     execs: {
    #       shells: [
    #         {
    #           name: ""
    #         }
    #       ],
    #       bins: [
    #         {
    #           name: ""
    #         }
    #       ]
    #     }
    #   }
    # ]

    # load the tunings into the env
    local trigger_count_minus_one=$(($(grep -E "alertmanager.resp.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.name"
        source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.enabled"
        source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.topic"
        source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.match"
        source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.description"

        # email
        local email_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.emails.[0-9]+.address" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$email_count_minus_one") ; do
            source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.responses.emails.$j.address"
        done

        # slack
        local slack_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.slacks.[0-9]+.url" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$slack_count_minus_one") ; do
            source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.responses.slacks.$j.url"
        done

        # exec shell
        local exec_shell_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.execs.shells.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$exec_shell_count_minus_one") ; do
            source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.responses.execs.shells.$j.name"
        done

        # exec bin
        local exec_bin_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.execs.bins.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$exec_bin_count_minus_one") ; do
            source hex_tuning $SETTINGS_TXT "alertmanager.resp.$i.responses.execs.bins.$j.name"
        done
    done

    # format the JSON string
    local output_count=0
    local output="["
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        local name_key="T_alertmanager_resp_${i}_name"
        local enabled_key="T_alertmanager_resp_${i}_enabled"
        local topic_key="T_alertmanager_resp_${i}_topic"
        local match_key="T_alertmanager_resp_${i}_match"
        local description_key="T_alertmanager_resp_${i}_description"

        local enabled="false"
        if [[ "${!enabled_key}" == "true" ]] ; then
            enabled="true"
        fi
        local match=${!match_key//_/\"}

        # email
        local e_count=0
        local e="["
        local email_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.emails.[0-9]+.address" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$email_count_minus_one") ; do
            local address_key="T_alertmanager_resp_${i}_responses_emails_${j}_address"
            if [[ "${!address_key}" == "" ]] ; then
                continue
            fi

            if [[ "$e_count" -gt 0 ]] ; then
                e+=","
            fi

            ((e_count++))
            e+=$(jq -c -n \
                --arg address "${!address_key}" \
                '{address: $address}')
        done
        e+="]"

        # slack
        local s_count=0
        local s="["
        local slack_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.slacks.[0-9]+.url" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$slack_count_minus_one") ; do
            local url_key="T_alertmanager_resp_${i}_responses_slacks_${j}_url"
            if [[ "${!url_key}" == "" ]] ; then
                continue
            fi

            if [[ "$s_count" -gt 0 ]] ; then
                s+=","
            fi

            ((s_count++))
            s+=$(jq -c -n \
                --arg url "${!url_key}" \
                '{url: $url}')
        done
        s+="]"

        # exec shell
        local es_count=0
        local es="["
        local exec_shell_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.execs.shells.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$exec_shell_count_minus_one") ; do
            local es_name_key="T_alertmanager_resp_${i}_responses_execs_shells_${j}_name"
            if [[ "${!es_name_key}" == "" ]] ; then
                continue
            fi

            if [[ "$es_count" -gt 0 ]] ; then
                es+=","
            fi

            ((es_count++))
            es+=$(jq -c -n \
                --arg name "${!es_name_key}" \
                '{name: $name}')
        done
        es+="]"

        # exec bin
        local eb_count=0
        local eb="["
        local exec_bin_count_minus_one=$(($(grep -E "alertmanager.resp.$i.responses.execs.bins.[0-9]+.name" $SETTINGS_TXT | wc -l) - 1))
        for j in $(seq 0 "$exec_bin_count_minus_one") ; do
            local eb_name_key="T_alertmanager_resp_${i}_responses_execs_bins_${j}_name"
            if [[ "${!eb_name_key}" == "" ]] ; then
                continue
            fi

            if [[ "$eb_count" -gt 0 ]] ; then
                eb+=","
            fi

            ((eb_count++))
            eb+=$(jq -c -n \
                --arg name "${!eb_name_key}" \
                '{name: $name}')
        done
        eb+="]"

        if [[ "$output_count" -gt 0 ]] ; then
            output+=","
        fi

        ((output_count++))
        output+=$(jq -c -n \
            --arg name "${!name_key}" \
            --arg enabled "$enabled" \
            --arg topic "${!topic_key}" \
            --arg match "$match" \
            --arg description "${!description_key}" \
            --argjson emails "$e" \
            --argjson slacks "$s" \
            --argjson execShells "$es" \
            --argjson execBins "$eb" \
            '{name: $name, enabled: $enabled | test("true"), topic: $topic, match: $match, description: $description, emails: $emails, slacks: $slacks, execs: {shells: $execShells, bins: $execBins}}')
    done
    output+="]"

    # output
    jq -c -n "$output"
}

alert_put_trigger()
{
    # input format: {
    #   name: "",
    #   enabled: true, // boolean
    #   topic: "",
    #   match: "",
    #   description: "",
    #   responses: {
    #     emails: ["", ""],
    #     slacks: ["", ""],
    #     execs: {
    #       shells: ["", ""],
    #       bins: ["", ""],
    #     },
    #   },
    # }

    # process inputs
    local input=${1:-""}
    local name=$(echo $input | jq -r '.name')
    local enabled=$(echo $input | jq -r '.enabled')
    if [[ "x$enabled" == "xtrue" ]] ; then
        enabled="true"
    else
        enabled="false"
    fi
    local topic=$(echo $input | jq -r '.topic')
    local match=$(echo $input | jq -r '.match')
    local description=$(echo $input | jq -r '.description')

    # some default values for triggers with specific names
    if [[ "$name" == "$RESERVED_TRIGGER_ADMIN" ]] ; then
        topic="events"
        match="\"severity\" == 'W' OR \"severity\" == 'E' OR \"severity\" == 'C'"
    elif [[ "$name" == "$RESERVED_TRIGGER_INSTANCE" ]] ; then
        topic="instance-events"
        match="\"severity\" == 'W' OR \"severity\" == 'C'"
    fi

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    local setting_policy_file="/etc/policies/alert_setting/alert_setting1_0.yml"
    mkdir -p "$input_dir/alert_resp"
    cp -f "/etc/policies/alert_resp/alert_resp2_0.yml" "$input_dir/alert_resp/"
    local trigger_policy_file="$input_dir/alert_resp/alert_resp2_0.yml"
    local trigger_count_minus_one=$(($(yq '.triggers | length' $trigger_policy_file) - 1))
    local is_update="false"
    # update
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        if [[ "$name" == "$(yq ".triggers[$i].name" $trigger_policy_file)" ]] ; then
            yq -i ".triggers[$i].name = \"$name\"" $trigger_policy_file
            yq -i ".triggers[$i].enabled = \"$enabled\"" $trigger_policy_file
            yq -i ".triggers[$i].topic = \"$topic\"" $trigger_policy_file
            yq -i ".triggers[$i].match = \"${match//\"/\\\"}\"" $trigger_policy_file
            yq -i ".triggers[$i].description = \"$description\"" $trigger_policy_file

            # email
            yq -i "del(.triggers[$i].responses.emails)" $trigger_policy_file
            local email_count_minus_one=$(($(echo $input | jq -r '.responses.emails | length') - 1))
            local new_email_index="0"
            for j in $(seq 0 "$email_count_minus_one") ; do
                local email=$(echo $input | jq -r ".responses.emails[$j]")

                # check if the email is in the alert_setting policy
                local setting_email_count_minus_one=$(($(yq '.receiver.emails | length' $setting_policy_file) - 1))
                local does_exist="false"
                for k in $(seq 0 "$setting_email_count_minus_one") ; do
                    if [[ "$email" == "$(yq ".receiver.emails[$k].address" $setting_policy_file)" ]] ; then
                        does_exist="true"
                    fi
                done
                if [[ "$does_exist" == "false" ]] ; then
                    continue
                fi

                yq -i ".triggers[$i].responses.emails[$new_email_index].address = \"$email\"" $trigger_policy_file
                ((new_email_index++))
            done

            # slack
            yq -i "del(.triggers[$i].responses.slacks)" $trigger_policy_file
            local slack_count_minus_one=$(($(echo $input | jq -r '.responses.slacks | length') - 1))
            local new_slack_index="0"
            for j in $(seq 0 "$slack_count_minus_one") ; do
                local slack=$(echo $input | jq -r ".responses.slacks[$j]")

                # check if the slack is in the alert_setting policy
                local setting_slack_count_minus_one=$(($(yq '.receiver.slacks | length' $setting_policy_file) - 1))
                local does_exist="false"
                for k in $(seq 0 "$setting_slack_count_minus_one") ; do
                    if [[ "$slack" == "$(yq ".receiver.slacks[$k].url" $setting_policy_file)" ]] ; then
                        does_exist="true"
                    fi
                done
                if [[ "$does_exist" == "false" ]] ; then
                    continue
                fi

                yq -i ".triggers[$i].responses.slacks[$new_slack_index].url = \"$slack\"" $trigger_policy_file
                ((new_slack_index++))
            done

            # exec shell
            yq -i "del(.triggers[$i].responses.execs.shells)" "$trigger_policy_file"
            local exec_shell_count_minus_one=$(($(echo "$input" | jq -r '.responses.execs.shells | length') - 1))
            local new_exec_shell_index="0"
            for j in $(seq 0 "$exec_shell_count_minus_one") ; do
                local shell=$(echo "$input" | jq -r ".responses.execs.shells[$j]")

                # check if the exec shell is in the alert_setting policy
                local setting_exec_shell_count_minus_one=$(($(yq '.receiver.execs.shells | length' "$setting_policy_file") - 1))
                local does_exist="false"
                for k in $(seq 0 "$setting_exec_shell_count_minus_one") ; do
                    if [[ "$shell" == "$(yq ".receiver.execs.shells[$k].name" "$setting_policy_file")" ]] ; then
                        does_exist="true"
                    fi
                done
                if [[ "$does_exist" == "false" ]] ; then
                    continue
                fi

                yq -i ".triggers[$i].responses.execs.shells[$new_exec_shell_index].name = \"$shell\"" "$trigger_policy_file"
                ((new_exec_shell_index++))
            done

            # exec bin
            yq -i "del(.triggers[$i].responses.execs.bins)" "$trigger_policy_file"
            local exec_bin_count_minus_one=$(($(echo "$input" | jq -r '.responses.execs.bins | length') - 1))
            local new_exec_bin_index="0"
            for j in $(seq 0 "$exec_bin_count_minus_one") ; do
                local bin=$(echo "$input" | jq -r ".responses.execs.bins[$j]")

                # check if the exec bin is in the alert_setting policy
                local setting_exec_bin_count_minus_one=$(($(yq '.receiver.execs.bins | length' "$setting_policy_file") - 1))
                local does_exist="false"
                for k in $(seq 0 "$setting_exec_bin_count_minus_one") ; do
                    if [[ "$bin" == "$(yq ".receiver.execs.bins[$k].name" "$setting_policy_file")" ]] ; then
                        does_exist="true"
                    fi
                done
                if [[ "$does_exist" == "false" ]] ; then
                    continue
                fi

                yq -i ".triggers[$i].responses.execs.bins[$new_exec_bin_index].name = \"$bin\"" "$trigger_policy_file"
                ((new_exec_bin_index++))
            done

            is_update="true"
        fi
    done
    # add
    if [[ "$is_update" == "false" ]] ; then
        yq -i ".triggers[$(($trigger_count_minus_one + 1))].name = \"$name\"" $trigger_policy_file
        yq -i ".triggers[$(($trigger_count_minus_one + 1))].enabled = \"$enabled\"" $trigger_policy_file
        yq -i ".triggers[$(($trigger_count_minus_one + 1))].topic = \"$topic\"" $trigger_policy_file
        yq -i ".triggers[$(($trigger_count_minus_one + 1))].match = \"${match//\"/\\\"}\"" $trigger_policy_file
        yq -i ".triggers[$(($trigger_count_minus_one + 1))].description = \"$description\"" $trigger_policy_file

        # email
        yq -i "del(.triggers[$(($trigger_count_minus_one + 1))].responses.emails)" $trigger_policy_file
        local email_count_minus_one=$(($(echo $input | jq -r '.responses.emails | length') - 1))
        local new_email_index="0"
        for j in $(seq 0 "$email_count_minus_one") ; do
            local email=$(echo $input | jq -r ".responses.emails[$j]")

            # check if the email is in the alert_setting policy
            local setting_email_count_minus_one=$(($(yq '.receiver.emails | length' $setting_policy_file) - 1))
            local does_exist="false"
            for k in $(seq 0 "$setting_email_count_minus_one") ; do
                if [[ "$email" == "$(yq ".receiver.emails[$k].address" $setting_policy_file)" ]] ; then
                    does_exist="true"
                fi
            done
            if [[ "$does_exist" == "false" ]] ; then
                continue
            fi

            yq -i ".triggers[$(($trigger_count_minus_one + 1))].responses.emails[$new_email_index].address = \"$email\"" $trigger_policy_file
            ((new_email_index++))
        done

        # slack
        yq -i "del(.triggers[$(($trigger_count_minus_one + 1))].responses.slacks)" $trigger_policy_file
        local slack_count_minus_one=$(($(echo $input | jq -r '.responses.slacks | length') - 1))
        local new_slack_index="0"
        for j in $(seq 0 "$slack_count_minus_one") ; do
            local slack=$(echo $input | jq -r ".responses.slacks[$j]")

            # check if the slack is in the alert_setting policy
            local setting_slack_count_minus_one=$(($(yq '.receiver.slacks | length' $setting_policy_file) - 1))
            local does_exist="false"
            for k in $(seq 0 "$setting_slack_count_minus_one") ; do
                if [[ "$slack" == "$(yq ".receiver.slacks[$k].url" $setting_policy_file)" ]] ; then
                    does_exist="true"
                fi
            done
            if [[ "$does_exist" == "false" ]] ; then
                continue
            fi

            yq -i ".triggers[$(($trigger_count_minus_one + 1))].responses.slacks[$new_slack_index].url = \"$slack\"" $trigger_policy_file
            ((new_slack_index++))
        done

        # exec shell
        yq -i "del(.triggers[$(($trigger_count_minus_one + 1))].responses.execs.shells)" "$trigger_policy_file"
        local exec_shell_count_minus_one=$(($(echo "$input" | jq -r '.responses.execs.shells | length') - 1))
        local new_exec_shell_index="0"
        for j in $(seq 0 "$exec_shell_count_minus_one") ; do
            local shell=$(echo "$input" | jq -r ".responses.execs.shells[$j]")

            # check if the exec shell is in the alert_setting policy
            local setting_exec_shell_count_minus_one=$(($(yq '.receiver.execs.shells | length' "$setting_policy_file") - 1))
            local does_exist="false"
            for k in $(seq 0 "$setting_exec_shell_count_minus_one") ; do
                if [[ "$shell" == "$(yq ".receiver.execs.shells[$k].name" "$setting_policy_file")" ]] ; then
                    does_exist="true"
                fi
            done
            if [[ "$does_exist" == "false" ]] ; then
                continue
            fi

            yq -i ".triggers[$(($trigger_count_minus_one + 1))].responses.execs.shells[$new_exec_shell_index].name = \"$shell\"" "$trigger_policy_file"
            ((new_exec_shell_index++))
        done

        # exec bin
        yq -i "del(.triggers[$(($trigger_count_minus_one + 1))].responses.execs.bins)" "$trigger_policy_file"
        local exec_bin_count_minus_one=$(($(echo "$input" | jq -r '.responses.execs.bins | length') - 1))
        local new_exec_bin_index="0"
        for j in $(seq 0 "$exec_bin_count_minus_one") ; do
            local bin=$(echo "$input" | jq -r ".responses.execs.bins[$j]")

            # check if the exec bin is in the alert_setting policy
            local setting_exec_bin_count_minus_one=$(($(yq '.receiver.execs.bins | length' "$setting_policy_file") - 1))
            local does_exist="false"
            for k in $(seq 0 "$setting_exec_bin_count_minus_one") ; do
                if [[ "$bin" == "$(yq ".receiver.execs.bins[$k].name" "$setting_policy_file")" ]] ; then
                    does_exist="true"
                fi
            done
            if [[ "$does_exist" == "false" ]] ; then
                continue
            fi

            yq -i ".triggers[$(($trigger_count_minus_one + 1))].responses.execs.bins[$new_exec_bin_index].name = \"$bin\"" "$trigger_policy_file"
            ((new_exec_bin_index++))
        done
    fi

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_add_update_trigger_exec()
{
    # $1: name
    # $2: enabled (true/false)
    # $3: topic
    # $4: match
    # $5: description
    # $6: exec_name
    # $7: exec_type

    # process inputs
    local name=${1:-""}
    local enabled=${2:-""}
    if [[ "x$enabled" == "xtrue" ]] ; then
        enabled="true"
    else
        enabled="false"
    fi
    local topic=${3:-""}
    local match=${4:-""}
    local description=${5:-""}
    local exec_name=${6:-""}
    local exec_type=${7:-""}
    if [[ "$exec_type" != "shell" && "$exec_type" != "bin" ]] ; then
        return 1
    fi

    # create the payload
    local payload="$(jq -c -n \
        --arg name "$name" \
        --arg enabled "$enabled" \
        --arg topic "$topic" \
        --arg match "$match" \
        --arg description "$description" \
        '{
name: $name,
enabled: $enabled | test("true"),
topic: $topic,
match: $match,
description: $description,
responses: {
        emails: [],
        slacks: [],
        execs: {
            shells: [],
            bins: []
        }
    }
}')"
    if [[ "$exec_type" == "shell" ]] ; then
        payload="$(echo "$payload" | jq -c ".responses.execs.shells[0] = \"$exec_name\"")"
    else
        payload="$(echo "$payload" | jq -c ".responses.execs.bins[0] = \"$exec_name\"")"
    fi

    alert_put_trigger "$payload"
    local ret=$?
    return $ret
}

alert_delete_trigger()
{
    # input format: {
    #   name: "",
    # }

    # process inputs
    local input=${1:-""}
    local name="$(echo "$input" | jq -r '.name')"
    local is_reserved="false"

    if [[ "$name" == "$RESERVED_TRIGGER_ADMIN" || "$name" == "$RESERVED_TRIGGER_INSTANCE" ]] ; then
        is_reserved="true"
    fi

    # prepare the environment
    local input_dir=$(MakeTempDir)

    # prepare the policy file
    mkdir -p "$input_dir/alert_resp"
    cp -f "/etc/policies/alert_resp/alert_resp2_0.yml" "$input_dir/alert_resp/"
    local policy_file="$input_dir/alert_resp/alert_resp2_0.yml"

    # delete the trigger
    local trigger_count_minus_one=$(($(yq '.triggers | length' "$policy_file") - 1))
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        if [[ "$name" == "$(yq ".triggers[$i].name" "$policy_file")" ]] ; then
            if [[ "$is_reserved" == "true" ]] ; then
                yq -i ".triggers[$i].enabled = \"false\"" "$policy_file"
                yq -i ".triggers[$i].description = \"\"" "$policy_file"
                yq -i "del(.triggers[$i].responses)" "$policy_file"
                yq -i ".triggers[$i].responses.emails[0].address = \"\"" "$policy_file"
                yq -i ".triggers[$i].responses.slacks[0].url = \"\"" "$policy_file"
                yq -i ".triggers[$i].responses.execs.shells[0].name = \"\"" "$policy_file"
                yq -i ".triggers[$i].responses.execs.bins[0].name = \"\"" "$policy_file"
            else
                yq -i "del(.triggers[$i])" "$policy_file"
            fi
        fi
    done

    # apply the changes
    $HEX_CFG apply $input_dir
    local ret=$?
    RemoveTempFiles
    return $ret
}

alert_get_full_trigger()
{
    # output format: {
    #   setting: {
    #     titlePrefix: "",
    #     sender: {
    #       email: {
    #         host: "",
    #         port: "",
    #         username: "",
    #         password: "",
    #         from: "",
    #         auth: false,
    #         tls: ""
    #       }
    #     },
    #     receiver: {
    #       emails: [
    #         {
    #           address: "",
    #           note: ""
    #         }
    #       ],
    #       slacks: [
    #         {
    #           url: "",
    #           username: "",
    #           description: "",
    #           workspace: "",
    #           channel: ""
    #         }
    #       ],
    #       execs: {
    #         shells: [
    #           {
    #             name: ""
    #           }
    #         ],
    #         bins: [
    #           {
    #             name: ""
    #           }
    #         ]
    #       }
    #     }
    #   },
    #   triggers: [
    #     {
    #       name: "",
    #       enabled: true,
    #       topic: "",
    #       match: "",
    #       description: "",
    #       emails: [
    #         {
    #           address: "",
    #           note: ""
    #         }
    #       ],
    #       slacks: [
    #         {
    #           url: "",
    #           username: "",
    #           description: "",
    #           workspace: "",
    #           channel: ""
    #         }
    #       ],
    #       execs: {
    #         shells: [
    #           {
    #             name: ""
    #           }
    #         ],
    #         bins: [
    #           {
    #             name: ""
    #           }
    #         ]
    #       }
    #     }
    #   ]
    # }

    # join
    local setting=$(alert_get_setting)
    local triggers=$(alert_get_trigger)
    local full_triggers="$triggers"
    local trigger_count_minus_one=$(($(echo $triggers | jq -r 'length') - 1))
    for i in $(seq 0 "$trigger_count_minus_one") ; do
        # email
        local email_count_minus_one=$(($(echo $triggers | jq -r ".[$i].emails | length") - 1))
        for j in $(seq 0 "$email_count_minus_one") ; do
            local setting_email_count_minus_one=$(($(echo $setting | jq -r ".receiver.emails | length") - 1))
            for k in $(seq 0 "$setting_email_count_minus_one") ; do
                local email=$(echo $triggers | jq -r ".[$i].emails[$j].address")
                local setting_email=$(echo $setting | jq -r ".receiver.emails[$k].address")
                if [[ "$email" == "$setting_email" ]] ; then
                    local note=$(echo $setting | jq -r ".receiver.emails[$k].note")
                    full_triggers=$(echo $full_triggers | jq ".[$i].emails[$j].note = \"$note\"")
                fi
            done
        done

        # slack
        local slack_count_minus_one=$(($(echo $triggers | jq -r ".[$i].slacks | length") - 1))
        for j in $(seq 0 "$slack_count_minus_one") ; do
            local setting_slack_count_minus_one=$(($(echo $setting | jq -r ".receiver.slacks | length") - 1))
            for k in $(seq 0 "$setting_slack_count_minus_one") ; do
                local slack=$(echo $triggers | jq -r ".[$i].slacks[$j].url")
                local setting_slack=$(echo $setting | jq -r ".receiver.slacks[$k].url")
                if [[ "$slack" == "$setting_slack" ]] ; then
                    local username=$(echo $setting | jq -r ".receiver.slacks[$k].username")
                    full_triggers=$(echo $full_triggers | jq ".[$i].slacks[$j].username = \"$username\"")
                    local description=$(echo $setting | jq -r ".receiver.slacks[$k].description")
                    full_triggers=$(echo $full_triggers | jq ".[$i].slacks[$j].description = \"$description\"")
                    local workspace=$(echo $setting | jq -r ".receiver.slacks[$k].workspace")
                    full_triggers=$(echo $full_triggers | jq ".[$i].slacks[$j].workspace = \"$workspace\"")
                    local channel=$(echo $setting | jq -r ".receiver.slacks[$k].channel")
                    full_triggers=$(echo $full_triggers | jq ".[$i].slacks[$j].channel = \"$channel\"")
                fi
            done
        done
    done

    # output
    jq -c -n \
        --argjson setting "$setting" \
        --argjson triggers "$full_triggers" \
        '{setting: $setting, triggers: $triggers}'
}
