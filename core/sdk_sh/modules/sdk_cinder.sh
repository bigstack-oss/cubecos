# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

CINDER_USER_INPUT_MODEL_DIRECTORY="/etc/cube/cos/cinder/models"
CINDER_BUILTIN_MODEL_DIRECTORY="/usr/share/cube/cos/cinder/builtin_models"
CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY="/etc/cinder/backends"
CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY="/etc/cube/cos/cinder/storage_extra_configs_ownership"
CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY="/etc/cinder/external_storage_extra_configs"
# $state_path/mnt in cinder.conf: where the NFS driver mounts each share
CINDER_NFS_MOUNT_POINT_BASE="/store/cinder/mnt"

ERROR_CINDER_WRITE_MODEL_FILE_FAILED="1"
ERROR_CINDER_WRITE_MULTIPATH_CONFIG_FAILED="2"
ERROR_CINDER_WRITE_EXT_STORAGE_BACKEND_CONFIG_FAILED="3"
ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_OWNERSHIP_FAILED="4"
ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_FAILED="5"
ERROR_CINDER_APPLY_EXT_STORAGE_FAILED="6"
ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED="7"
ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_FAILED="8"

cinder_is_all_true()
{
    local lines="${1:-""}"

    while read -r line ; do
        if [ -z "$line" ]; then
            continue
        fi

        if [[ "$line" != "true" ]] ; then
            return 1
        fi
    done <<< "$lines"

    return 0
}

cinder_are_services_up()
{
    local exec_output=""
    local exec_error=""

    local storage_backends="${1:-""}"

    _hex_function exec_output exec_error $OPENSTACK volume service list -c Binary -c Host -c State -f json
    if ! is_valid_json "$exec_output" ; then
        # the status is not a valid JSON string
        return 1
    fi
    local status="$exec_output"

    _hex_function_ret cinder_is_all_true "$(echo "$status" | jq -r ".[] | select(.Binary == \"cinder-scheduler\") | .State | test(\"up\")")"
    local isSchedulerUp="$?"
    if [[ "$isSchedulerUp" != "0" ]] ; then
        # cinder-scheduler is not up
        return 2
    fi

    _hex_function_ret cinder_is_all_true "$(echo "$status" | jq -r ".[] | select(.Binary == \"cinder-backup\") | .State | test(\"up\")")"
    local isBackupUp="$?"
    if [[ "$isBackupUp" != "0" ]] ; then
        # cinder-backup is not up
        return 3
    fi

    local isVolumeUp="0"
    if [ ! -z "$storage_backends" ] ; then
        while read -r backend ; do
            _hex_function_ret cinder_is_all_true "$(echo "$status" | jq -r ".[] | select(.Binary == \"cinder-volume\" and .Host == \"${backend//\"/}\") | .State | test(\"up\")")"
            isVolumeUp="$?"

            if [[ "$isVolumeUp" != "0" ]] ; then
                # cinder-volume is not up for this storage backend
                return 4
            fi
        done <<< "$(echo "$storage_backends" | tr ',' '\n')"
    else
        _hex_function_ret cinder_is_all_true "$(echo "$status" | jq -r ".[] | select(.Binary == \"cinder-volume\") | .State | test(\"up\")")"
        isVolumeUp="$?"

        if [[ "$isVolumeUp" != "0" ]] ; then
            # cinder-volume is not up for all storage backends
            return 4
        fi
    fi

    return 0
}

cinder_wait_for_services_up()
{
    local storage_backends="${1:-""}"
    local timeout="${2:-10}"

    local i=0
    while [ $i -lt $timeout ] ; do
        if cinder_are_services_up "$storage_backends" ; then
            break
        else
            sleep 1
        fi
        i=$(expr $i + 1)
    done
    [ $i -lt $timeout ]
}

# Restart the cinder-volume pacemaker singleton once, from any control, after
# every control applied a backend change. 0 when not HA.
cinder_restart_volume()
{
    if ! pcs resource config cinder-volume >/dev/null 2>&1 ; then
        return 0
    fi
    pcs resource restart cinder-volume >/dev/null
}

# Drop the cinder-volume service record of a removed backend $1
# (<host>@<backend>); left behind it stays "down" and fails BlockStor
cinder_remove_volume_service()
{
    local host="${1:-""}"
    [ -n "$host" ] || return 1
    if ! $OPENSTACK volume service list --service cinder-volume -f value -c Host 2>/dev/null | grep -qxF -- "$host" ; then
        return 0
    fi
    _hex_function_ret $OPENSTACK volume service set --disable "$host" "cinder-volume"
    _hex_function_ret /usr/bin/cinder-manage service remove "cinder-volume" "$host"
}

# 0 if the cinder-volume service record $1 (<host>@<backend>) is disabled
cinder_is_volume_service_disabled()
{
    local host="${1:-""}"
    [ -n "$host" ] || return 1
    $OPENSTACK volume service list --service cinder-volume -f json 2>/dev/null \
        | jq -e --arg h "$host" 'any(.[]; .Host == $h and .Status == "disabled")' >/dev/null 2>&1
}

# Wait up to $2 seconds of wall clock (default 60) until every cinder-volume
# backend in $1 (comma-separated <host>@<backend>) is up and reports a pool,
# i.e. its driver initialized. Prints the backends that are not; 0 if none.
cinder_wait_for_backends_ready()
{
    local backends="${1:-""}"
    local timeout="${2:-60}"
    local deadline=$((SECONDS + timeout))
    local pending="" backend="" services="" pools=""

    while : ; do
        services="$($OPENSTACK volume service list --service cinder-volume -f json 2>/dev/null)"
        pools="$($OPENSTACK volume backend pool list -f value -c Name 2>/dev/null)"
        pending=""
        for backend in ${backends//,/ } ; do
            if [ "$(echo "$services" | jq -r --arg h "$backend" \
                    'any(.[]; .Host == $h and .State == "up")' 2>/dev/null)" == "true" ] \
                && echo "$pools" | awk -v p="${backend}#" 'index($0, p) == 1 {f=1} END {exit !f}' ; then
                continue
            fi
            pending+="${pending:+,}${backend}"
        done
        if [ -z "$pending" ] || [ $SECONDS -ge $deadline ] ; then
            break
        fi
        sleep 2
    done

    echo -n "$pending"
    [ -z "$pending" ]
}

# Wait up to $2 seconds of wall clock (default 60) until no backend in $1
# (comma-separated <host>@<backend>) reports a pool, i.e. cinder-volume runs
# without it. Prints the backends still pooled (all if pools can't be read).
cinder_wait_for_backends_gone()
{
    local backends="${1:-""}"
    local timeout="${2:-60}"
    local deadline=$((SECONDS + timeout))
    local pending="" backend="" pools=""

    while : ; do
        pending=""
        if pools="$($OPENSTACK volume backend pool list -f value -c Name 2>/dev/null)" ; then
            for backend in ${backends//,/ } ; do
                echo "$pools" | awk -v p="${backend}#" 'index($0, p) == 1 {f=1} END {exit !f}' &&
                    pending+="${pending:+,}${backend}"
            done
        else
            pending="$backends"
        fi
        if [ -z "$pending" ] || [ $SECONDS -ge $deadline ] ; then
            break
        fi
        sleep 3
    done

    echo -n "$pending"
    [ -z "$pending" ]
}

cinder_get_model_file_name()
{
    local driver="${1:-""}"

    local output="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<< "$driver")"
    output="${output#"cinder.volume.drivers."}"
    output="${output//./-}"

    echo -n "$output"
}

cinder_write_model_file()
{
    local exec_output=""
    local exec_error=""

    local file_name="${1:-""}"
    local model="${2:-""}"

    if [ -z "$file_name" ] ; then
        return "$ERROR_CINDER_WRITE_MODEL_FILE_FAILED"
    fi

    if ! is_valid_json "$model" ; then
        # The model is not a valid JSON string.
        return "$ERROR_JSON_INVALID_JSON"
    fi

    # output the model config to /etc/cube/cos/cinder/models as a YAML file
    _hex_function exec_output exec_error yq -p=json -o=yaml <(printf "%s" "$model")
    if [[ "$?" != "0" ]] ; then
        # The conversion from JSON to YAML failed.
        return "$ERROR_JSON_PARSING_FAILED"
    fi
    _hex_function_ret filesystem_write_file "${CINDER_USER_INPUT_MODEL_DIRECTORY}/${file_name}.yaml" "$exec_output"
    if [[ "$?" != "0" ]] ; then
        # Failed to write the model file.
        return "$ERROR_CINDER_WRITE_MODEL_FILE_FAILED"
    fi
}

cinder_marshal_multipath_conf()
{
    local exec_output=""
    local exec_error=""

    local multipath="${1:-""}"

    local section=""
    local section_name=""
    local attributes=""
    local attribute=""
    local sub_sections=""
    local sub_section=""
    local sub_section_name=""
    local key=""
    local value=""
    local output=""

    if ! is_valid_json "$multipath" ; then
        # The config is not a valid JSON.
        return "$ERROR_JSON_INVALID_JSON"
    fi
    if ! json_is_array "$multipath" ; then
        # The config is not an array.
        return "$ERROR_JSON_NOT_ARRAY"
    fi

    while read -r section ; do
        if [ -z "$section" ] ; then
            continue
        fi

        if ! json_has_key "$section" "section" ; then
            # Field section should exist.
            return "$ERROR_JSON_KEY_MISSING"
        fi
        if ! json_has_key "$section" "attributes" ; then
            # Field attributes should exist.
            return "$ERROR_JSON_KEY_MISSING"
        fi
        if ! json_has_key "$section" "subSections" ; then
            # Field subSections should exist.
            return "$ERROR_JSON_KEY_MISSING"
        fi

        # section name
        section_name="$(json_get_value "$section" ".section")"
        output+="${section_name} {\n"

        # section attributes
        attributes="$(json_get_compact_value "$section" ".attributes")"
        if ! json_is_array "$attributes" ; then
            # Field attributes is not an array.
            return "$ERROR_JSON_NOT_ARRAY"
        fi

        while read -r attribute ; do
            if [ -z "$attribute" ] ; then
                continue
            fi

            if ! json_has_key "$attribute" "key" ; then
                # Field key should exist.
                return "$ERROR_JSON_KEY_MISSING"
            fi
            if ! json_has_key "$attribute" "value" ; then
                # Field value should exist.
                return "$ERROR_JSON_KEY_MISSING"
            fi

            key="$(json_get_value "$attribute" ".key")"
            value="$(json_get_value "$attribute" ".value")"

            output+="    ${key} \"${value}\"\n"
        done <<< "$(echo "$attributes" | jq -c ".[]")"

        # section subsections
        sub_sections="$(json_get_compact_value "$section" ".subSections")"
        if ! json_is_array "$sub_sections" ; then
            # Field subSections is not an array.
            return "$ERROR_JSON_NOT_ARRAY"
        fi

        while read -r sub_section ; do
            if [ -z "$sub_section" ] ; then
                continue
            fi

            if ! json_has_key "$sub_section" "section" ; then
                # Field section should exist.
                return "$ERROR_JSON_KEY_MISSING"
            fi
            if ! json_has_key "$sub_section" "attributes" ; then
                # Field attributes should exist.
                return "$ERROR_JSON_KEY_MISSING"
            fi

            sub_section_name="$(json_get_value "$sub_section" ".section")"
            output+="    ${sub_section_name} {\n"

            attributes="$(json_get_compact_value "$sub_section" ".attributes")"
            if ! json_is_array "$attributes" ; then
                # Field attributes is not an array.
                return "$ERROR_JSON_NOT_ARRAY"
            fi

            while read -r attribute ; do
                if [ -z "$attribute" ] ; then
                    continue
                fi

                if ! json_has_key "$attribute" "key" ; then
                    # Field key should exist.
                    return "$ERROR_JSON_KEY_MISSING"
                fi
                if ! json_has_key "$attribute" "value" ; then
                    # Field value should exist.
                    return "$ERROR_JSON_KEY_MISSING"
                fi

                key="$(json_get_value "$attribute" ".key")"
                value="$(json_get_value "$attribute" ".value")"

                output+="        ${key} \"${value}\"\n"
            done <<< "$(echo "$attributes" | jq -c ".[]")"

            output+="    }\n"
        done <<< "$(echo "$sub_sections" | jq -c ".[]")"

        output+="}\n"
    done <<< "$(echo "$multipath" | jq -c ".[]")"

    echo -e "$output"
}

cinder_unmarshal_multipath_conf()
{
    local multipath_setting="${1:-""}"

    local output="[]"

    local line=""
    local section="{}"
    local sub_section="{}"
    local in_section="false"
    local in_sub_section="false"
    local section_name=""
    local sub_section_name=""
    local key=""
    local value=""
    while read -r line ; do
        if [[ "$in_section" != "true" ]] ; then
            if [[ "$line" =~ "{" ]] ; then
                section_name="$(awk '{ print $1; exit; }' <<< "$line")"

                if _hex_function exec_output exec_error \
                    jq -c -n \
                    --arg sectionName "$section_name" \
                    '{section: $sectionName, attributes: [], subSections: []}' ; then
                    section="$exec_output"
                    in_section="true"
                fi
            fi
        else
            if [[ "$in_sub_section" != "true" ]] ; then
                if [[ "$line" =~ "}" ]] ; then
                    in_section="false"

                    if _hex_function exec_output exec_error \
                        jq -c \
                        --argjson section "$section" \
                        '. += [$section]' \
                        <(printf "%s" "$output") ; then
                        output="$exec_output"
                    fi
                elif [[ "$line" =~ "{" ]] ; then
                    sub_section_name="$(awk '{ print $1; exit; }' <<< "$line")"

                    if _hex_function exec_output exec_error \
                        jq -c -n \
                        --arg subSectionName "$sub_section_name" \
                        '{section: $subSectionName, attributes: []}' ; then
                        sub_section="$exec_output"
                        in_sub_section="true"
                    fi
                else
                    key="$(awk '{ print $1; exit; }' <<< "$line")"
                    key="${key##\"}"
                    key="${key%%\"}"

                    value="$(awk '{ print $2; exit; }' <<< "$line")"
                    value="${value##\"}"
                    value="${value%%\"}"

                    if [ -z "$key" ] || [ -z "$value" ] ; then
                        continue
                    fi

                    if _hex_function exec_output exec_error \
                        jq -c \
                        --arg key "$key" \
                        --arg value "$value" \
                        '.attributes += [{key: $key, value: $value}]' \
                        <(printf "%s" "$section") ; then
                        section="$exec_output"
                    fi
                fi
            else
                if [[ "$line" =~ "}" ]] ; then
                    in_sub_section="false"

                    if _hex_function exec_output exec_error \
                        jq -c \
                        --argjson subSection "$sub_section" \
                        '.subSections += [$subSection]' \
                        <(printf "%s" "$section") ; then
                        section="$exec_output"
                    fi
                else
                    key="$(awk '{ print $1; exit; }' <<< "$line")"
                    key="${key##\"}"
                    key="${key%%\"}"

                    value="$(awk '{ print $2; exit; }' <<< "$line")"
                    value="${value##\"}"
                    value="${value%%\"}"

                    if [ -z "$key" ] || [ -z "$value" ] ; then
                        continue
                    fi

                    if _hex_function exec_output exec_error \
                        jq -c \
                        --arg key "$key" \
                        --arg value "$value" \
                        '.attributes += [{key: $key, value: $value}]' \
                        <(printf "%s" "$sub_section") ; then
                        sub_section="$exec_output"
                    fi
                fi
            fi
        fi
    done <<< "$multipath_setting"

    echo -n "$output"
}

cinder_write_multipath_conf()
{
    local ret=""
    local file_name="${1:-""}"
    local multipath_conf="${2:-""}"

    if [ -z "$file_name" ] ; then
        return "$ERROR_CINDER_WRITE_MULTIPATH_CONFIG_FAILED"
    fi

    # set the multipath settings to /etc/multipath/conf.d
    _hex_function_ret filesystem_write_file "/etc/multipath/conf.d/${file_name}.conf" "$multipath_conf"
    if [[ "$?" != "0" ]] ; then
        # Failed to write the multipath config file.
        return "$ERROR_CINDER_WRITE_MULTIPATH_CONFIG_FAILED"
    fi
}

cinder_put_model()
{
    # input format : {
    #   driver: "",
    #   vendor: "",
    #   type: "",
    #   multipath: [
    #     {
    #       section: "",
    #       attributes: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #       subSections: [
    #         {
    #           section: "",
    #           attributes: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #     },
    #   ],
    #   storage: {
    #     service: {
    #       driverSection: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #       extraSettings: [
    #         {
    #           sectionHeader: "",
    #           settings: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #      extraConfigFiles: [
    #        {
    #          name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #          content: "", // base64 encoded file content
    #        },
    #      ],
    #     },
    #     volumeType: {
    #       settings: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #     },
    #     image: {
    #       useMultipath: true,
    #       forceMultipath: true,
    #     },
    #   },
    # }
    #
    # stdout format: {
    #   message: "",
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    local ret=""
    local input="${1:-""}"
    
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
        >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    # process inputs
    local driver="$(json_get_value "$input" ".driver")"
    if [ -z "$driver" ] ; then
        # The field driver is the ID, and it should not be blank.
        jq -c -n \
            '{message: "field driver should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # set the model file
    local model_file_name="$(cinder_get_model_file_name "$driver")"
    _hex_function_ret cinder_write_model_file "$model_file_name" "$input"
    ret="$?"
    if [[ "$ret" == "$ERROR_JSON_INVALID_JSON" ]] ; then
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_JSON_PARSING_FAILED" ]] ; then
        jq -c -n \
            '{message: "failed to convert the input JSON to YAML"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_CINDER_WRITE_MODEL_FILE_FAILED" ]] ; then
        jq -c -n \
            '{message: "failed to write the model file"}' \
            >&2
        return "$ret"
    fi

    # set multipath settings
    local multipath="$(json_get_value "$input" ".multipath")"
    local multipath_conf=""
    multipath_conf="$(cinder_marshal_multipath_conf "$multipath")"
    ret="$?"
    if [[ "$ret" == "$ERROR_JSON_INVALID_JSON" ]] ; then
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ret"
    elif [[  "$ret" == "$ERROR_JSON_KEY_MISSING" ]] ; then
        jq -c -n \
            '{message: "a field is missing"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_JSON_NOT_ARRAY" ]] ; then
        jq -c -n \
            '{message: "a field should be an array"}' \
            >&2
        return "$ret"
    fi
    _hex_function_ret cinder_write_multipath_conf "$model_file_name" "$multipath_conf"
    ret="$?"
    if [[ "$ret" != "0" ]] ; then
        jq -c -n \
            '{message: "failed to write the multipath config file"}' \
            >&2
        return "$ERROR_CINDER_WRITE_MULTIPATH_CONFIG_FAILED"
    fi

    # apply multipathd changes
    if is_compute_node ; then
        # multipathd is only need by nova-compute on compute nodes
        _hex_function_ret systemctl reload multipathd
    fi

    jq -c -n \
        --arg message "model ${driver} created" \
        '{message: $message}'
}

cinder_put_models()
{
    # input format: [
    #   {
    #     driver: "",
    #     vendor: "",
    #     type: "",
    #     multipath: [
    #       {
    #         section: "",
    #         attributes: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #         subSections: [
    #           {
    #             section: "",
    #             attributes: [
    #               {
    #                 key: "",
    #                 value: "",
    #               },
    #             ],
    #           },
    #         ],
    #       },
    #     ],
    #     storage: {
    #       service: {
    #         driverSection: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #         extraSettings: [
    #           {
    #             sectionHeader: "",
    #             settings: [
    #               {
    #                 key: "",
    #                 value: "",
    #               },
    #             ],
    #           },
    #         ],
    #       extraConfigFiles: [
    #         {
    #           name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #           content: "", // base64 encoded file content
    #         },
    #       ],
    #       },
    #       volumeType: {
    #         settings: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #       },
    #       image: {
    #         useMultipath: true,
    #         forceMultipath: true,
    #       },
    #     },
    #   }
    # ]
    #
    # stdout format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""

    local input="${1:-""}"

    local created_drivers=""

    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
        >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi
    if ! json_is_array "$input" ; then
        # The input is not an array.
        jq -c -n \
            '{message: "the input should be an array"}' \
            >&2
        return "$ERROR_JSON_NOT_ARRAY"
    fi

    local driver=""
    local model_file_name=""
    while read -r model ; do
        driver="$(json_get_value "$model" ".driver")"
        if [ -z "$driver" ] ; then
            # The field driver is the ID, and it should not be blank.
            # Skip it silently.
            continue
        fi

        model_file_name="$(cinder_get_model_file_name "$driver")"
        _hex_function_ret cinder_write_model_file "$model_file_name" "$model"
        if [[ "$?" != "0" ]] ; then
            # Skip it silently.
            continue
        fi

        local multipath="$(json_get_value "$model" ".multipath")"
        local multipath_conf=""
        multipath_conf="$(cinder_marshal_multipath_conf "$multipath")"
        if [[ "$?" != "0" ]] ; then
            # Skip it silently.
            continue
        fi
        _hex_function_ret cinder_write_multipath_conf "$model_file_name" "$multipath_conf"
        if [[ "$?" != "0" ]] ; then
            # Skip it silently.
            continue
        fi

        if [ -z "$created_drivers" ] ; then
            created_drivers+="${driver}"
        else
            created_drivers+=",${driver}"
        fi
    done <<< "$(echo "$input" | jq -c ".[]")"

    # apply multipathd changes
    if is_compute_node ; then
        # multipathd is only need by nova-compute on compute nodes
        _hex_function_ret systemctl reload multipathd
    fi

    if [ -z "$created_drivers" ] ; then
        jq -c -n \
            --arg message "no model created" \
            '{message: $message}'
    else
        jq -c -n \
            --arg message "model ${created_drivers} created" \
            '{message: $message}'
    fi
}

cinder_get_model()
{
    # input format: {
    #   driver: "",
    # }
    #
    # stdout format : {
    #   driver: "",
    #   vendor: "",
    #   type: "",
    #   multipath: [
    #     {
    #       section: "",
    #       attributes: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #       subSections: [
    #         {
    #           section: "",
    #           attributes: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #     },
    #   ],
    #   storage: {
    #     service: {
    #       driverSection: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #       extraSettings: [
    #         {
    #           sectionHeader: "",
    #           settings: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #      extraConfigFiles: [
    #        {
    #          name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #          content: "", // base64 encoded file content
    #        },
    #      ],
    #     },
    #     volumeType: {
    #       settings: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #     },
    #     image: {
    #       useMultipath: true,
    #       forceMultipath: true,
    #     },
    #   },
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""

    local input="${1:-""}"

    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi
    local driver="$(json_get_value "$input" ".driver")"
    if [ -z "$driver" ] ; then
        # The field driver is required.
        jq -c -n \
            '{message: "field driver should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    local model_file_name="$(cinder_get_model_file_name "$driver")"
    local model_file_path=""
    local user_input_model_file_path="${CINDER_USER_INPUT_MODEL_DIRECTORY}/${model_file_name}.yaml"
    local builtin_model_file_path="${CINDER_BUILTIN_MODEL_DIRECTORY}/${model_file_name}.yaml"
    if [ -f "$user_input_model_file_path" ] ; then
        model_file_path="$user_input_model_file_path"
    elif [ -f "$builtin_model_file_path" ] ; then
        model_file_path="$builtin_model_file_path"
    else
        jq -c -n \
            '{message: "the model does not exist"}' \
            >&2
        return 1
    fi

    _hex_function exec_output exec_error yq -p=yaml -o=json "$model_file_path"
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            '{message: "failed to output the model file as JSON}' \
            >&2
        return "$ERROR_JSON_PARSING_FAILED"
    fi

    json_get_compact_value "$exec_output" "."
}

cinder_get_models()
{
    # stdout format: [
    #   {
    #     driver: "",
    #     vendor: "",
    #     type: "",
    #     multipath: [
    #       {
    #         section: "",
    #         attributes: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #         subSections: [
    #           {
    #             section: "",
    #             attributes: [
    #               {
    #                 key: "",
    #                 value: "",
    #               },
    #             ],
    #           },
    #         ],
    #       },
    #     ],
    #     storage: {
    #       service: {
    #         driverSection: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #         extraSettings: [
    #           {
    #             sectionHeader: "",
    #             settings: [
    #               {
    #                 key: "",
    #                 value: "",
    #               },
    #             ],
    #           },
    #         ],
    #       extraConfigFiles: [
    #         {
    #           name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #           content: "", // base64 encoded file content
    #         },
    #       ],
    #       },
    #       volumeType: {
    #         settings: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #       },
    #       image: {
    #         useMultipath: true,
    #         forceMultipath: true,
    #       },
    #     },
    #   }
    # ]

    local exec_output=""
    local exec_error=""

    local models="[]"
    local model=""
    local driver=""
    declare -A model_set

    # iterate through user input models
    local file=""
    for file in "$CINDER_USER_INPUT_MODEL_DIRECTORY"/* ; do
        if [ ! -f "$file" ] ; then
            continue
        fi

        _hex_function exec_output exec_error yq -p=yaml -o=json "$file"
        if [[ "$?" != "0" ]] ; then
            # parsing failed, skip it silently
            continue
        fi
        model="$(json_get_compact_value "$exec_output" ".")"

        driver="$(json_get_value "$model" ".driver")"
        if [[ "$driver" == "" ]] ; then
            # field driver is missing, skip it silently
            continue
        fi
        if [[ -v model_set["$driver"] ]] ; then
            # duplicated model, skip it silently
            continue
        fi

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
                --argjson model "$model" \
                '. += [$model]' \
                <(printf "%s" "$models")
        if [[ "$?" != "0" ]] ; then
            # failed to add the model into array models, skip it silently
            continue
        fi
        models="$exec_output"
        model_set["$driver"]=1
    done

    # iterate through built-in models
    # if it is already defined in user input models, skip it
    for file in "$CINDER_BUILTIN_MODEL_DIRECTORY"/* ; do
        if [ ! -f "$file" ] ; then
            continue
        fi

        _hex_function exec_output exec_error yq -p=yaml -o=json "$file"
        if [[ "$?" != "0" ]] ; then
            # parsing failed, skip it silently
            continue
        fi
        model="$(json_get_compact_value "$exec_output" ".")"

        driver="$(json_get_value "$model" ".driver")"
        if [[ "$driver" == "" ]] ; then
            # field driver is missing, skip it silently
            continue
        fi
        if [[ -v model_set["$driver"] ]] ; then
            # duplicated model, skip it silently
            continue
        fi

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
                --argjson model "$model" \
                '. += [$model]' \
                <(printf "%s" "$models")
        if [[ "$?" != "0" ]] ; then
            # failed to add the model into array models, skip it silently
            continue
        fi
        models="$exec_output"
        model_set["$driver"]=1
    done

    json_get_compact_value "$models" "."
}

cinder_delete_model()
{
    # input format: {
    #   driver: "",
    # }
    #
    # stdout format: {
    #   message: "",
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""

    local input="${1:-""}"
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi
    local driver="$(json_get_value "$input" ".driver")"
    if [ -z "$driver" ] ; then
        # The field driver is required.
        jq -c -n \
            '{message: "field driver should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # remove the model file
    local model_file_name="$(cinder_get_model_file_name "$driver")"
    local model_file_path="${CINDER_USER_INPUT_MODEL_DIRECTORY}/${model_file_name}.yaml"
    if [ ! -f "$model_file_path" ] ; then
        jq -c -n \
            '{message: "the model does not exist"}' \
            >&2
        return 1
    fi
    rm -f "$model_file_path"

    # remove the multipath config file
    local multipath_conf_file_path="/etc/multipath/conf.d/${model_file_name}.conf"
    if [ -f "$multipath_conf_file_path" ] ; then
        rm -f "$multipath_conf_file_path"
    fi

    # restore the built-in model's multipath settings if it exists
    local builtin_model_file_path="${CINDER_BUILTIN_MODEL_DIRECTORY}/${model_file_name}.yaml"
    if [ -f "$builtin_model_file_path" ] ; then
        _hex_function exec_output exec_error yq -p=yaml -o=json "$builtin_model_file_path"
        if [[ "$?" != "0" ]] ; then
            jq -c -n \
                '{message: "failed to restore the built-in model multipath settings"}' \
                >&2
            return 2
        fi

        local multipath="$(json_get_value "$exec_output" ".multipath")"
        local multipath_conf=""
        multipath_conf="$(cinder_marshal_multipath_conf "$multipath")"
        if [[ "$?" != "0" ]] ; then
            jq -c -n \
                '{message: "failed to restore the built-in model multipath settings"}' \
                >&2
            return 2
        fi

        _hex_function_ret cinder_write_multipath_conf "$model_file_name" "$multipath_conf"
        if [[ "$?" != "0" ]] ; then
            jq -c -n \
                '{message: "failed to restore the built-in model multipath settings"}' \
                >&2
            return 2
        fi
    fi

    # apply multipathd changes
    if is_compute_node ; then
        # multipathd is only need by nova-compute on compute nodes
        _hex_function_ret systemctl reload multipathd
    fi

    jq -c -n \
        --arg message "model ${driver} deleted" \
        '{message: $message}'
}

cinder_get_active_multipath_setting()
{
    # stdout format: [
    #   {
    #     section: "",
    #     attributes: [
    #       {
    #         key: "",
    #         value: "",
    #       },
    #     ],
    #     subSections: [
    #       {
    #         section: "",
    #         attributes: [
    #           {
    #             key: "",
    #             value: "",
    #           },
    #         ],
    #       },
    #     ],
    #   },
    # ]

    local exec_output=""
    local exec_error=""

    local multipath_setting=""
    if ! _hex_function exec_output exec_error multipath -t ; then
        echo -n "[]"
        return 0
    fi
    multipath_setting="$exec_output"

    cinder_unmarshal_multipath_conf "$multipath_setting"
}

cinder_sync_models_from_control()
{
    # only applies to pure compute nodes
    if ! is_pure_compute_node ; then
        return 0
    fi

    local exec_output=""
    local exec_error=""

    # get the model list on local
    if ! _hex_function exec_output exec_error cinder_get_models ; then
        return 1
    fi
    local models_on_local="$exec_output"

    # get the model list on controls from the control node holding the vip
    if ! _hex_function exec_output exec_error remote_run "$(shared_id)" "${HEX_SDK} cinder_get_models" ; then
        return 1
    fi
    local models_on_controls="$exec_output"

    # delete models not on controls
    local driver=""
    declare -A model_set
    while read -r model ; do
        driver="$(json_get_value "$model" ".driver")"
        if [ -z "$driver" ] ; then
            # The field driver is the ID, and it should not be blank.
            # Skip it silently.
            continue
        fi

        model_set["$driver"]=1
    done <<< "$(echo "$models_on_controls" | jq -c ".[]")"

    while read -r model ; do
        driver="$(json_get_value "$model" ".driver")"
        if [ -z "$driver" ] ; then
            # The field driver is the ID, and it should not be blank.
            # Skip it silently.
            continue
        fi

        if [[ -v model_set["$driver"] ]] ; then
            # the model also exists on controls, do not delete it
            continue
        fi

        if ! _hex_function exec_output exec_error jq -c -n \
            --arg driver "$driver" \
                '{driver: $driver}' ; then
            continue
        fi

        if ! _hex_function_ret cinder_delete_model "$exec_output" ; then
            log_error "failed to delete model ${driver}"
        fi
    done <<< "$(echo "$models_on_local" | jq -c ".[]")"

    # put models from controls
    _hex_function_ret cinder_put_models "$models_on_controls"
}

cinder_get_storage_name()
{
    local storage_name="${1:-""}"

    local output="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<< "$storage_name")"
    output="${output//./-}"

    echo -n "$output"
}

cinder_marshal_storage_external_backend_conf()
{
    local exec_output=""
    local exec_error=""

    local external_backend="${1:-""}"
    local name="${2:-""}"
    local driver="${3:-""}"

    if ! is_valid_json "$external_backend" ; then
        # The input is not a valid JSON string.
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local settings=""
    local setting=""
    local key=""
    local value=""
    local config_section=""
    local config="[]"

    # prepare the config object of the driver section
    settings="$(json_get_value "$external_backend" ".driverSection")"
    if ! json_is_array "$settings" ; then
        return "$ERROR_JSON_NOT_ARRAY"
    fi
    config_section="$(jq -c -n \
        --arg name "$name" \
        --arg driver "$driver" \
        '{
header: $name,
attributes: [
    {
        key: "backend_host",
        value: $name
    },
    {
        key: "volume_backend_name",
        value: $name
    },
    {
        key: "volume_driver",
        value: $driver
    }
]}')"
    while read -r setting ; do
        key="$(json_get_value "$setting" ".key")"
        value="$(json_get_value "$setting" ".value")"

        if [[ "$key" == "backend_host" \
            || "$key" == "volume_backend_name" \
            || "$key" == "volume_driver" ]] ; then
            # driver section title, field backend_host, field volume_backend_name,
            # and field volume_driver are controlled fields
            continue
        fi

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
            --arg key "$key" \
            --arg value "$value" \
            '.attributes += [{key: $key, value: $value}]' \
            <(printf "%s" "$config_section")
        if [[ "$?" != "0" ]] ; then
            # failed to add the key value pair into the config object
            continue
        fi
        config_section="$exec_output"
    done <<< "$(echo "$settings" | jq -c ".[]")"
    _hex_function \
        exec_output \
        exec_error \
        jq -c \
        --argjson driverConfig "$config_section" \
        '. += [$driverConfig]' \
        <(printf "%s" "$config")
    if [[ "$?" == "0" ]] ; then
        config="$exec_output"
    fi

    # prepare the config objects of extraSettings sections
    local extra_settings="$(json_get_value "$external_backend" ".extraSettings")"
    if ! json_is_array "$extra_settings" ; then
        return "$ERROR_JSON_NOT_ARRAY"
    fi
    local section=""
    local section_header=""
    while read -r section ; do
        section_header="$(json_get_value "$section" ".sectionHeader")"
        if [ -z "$section_header" ] ; then
            # section header should not be blank
            continue
        fi

        config_section="$(jq -c -n \
            --arg header "$section_header" \
            '{header: $header, attributes: []}')"

        settings="$(json_get_value "$section" ".settings")"
        if ! json_is_array "$settings" ; then
            return "$ERROR_JSON_NOT_ARRAY"
        fi

        while read -r setting ; do
            key="$(json_get_value "$setting" ".key")"
            value="$(json_get_value "$setting" ".value")"

            _hex_function \
                exec_output \
                exec_error \
                jq -c \
                --arg key "$key" \
                --arg value "$value" \
                '.attributes += [{key: $key, value: $value}]' \
                <(printf "%s" "$config_section")
            if [[ "$?" != "0" ]] ; then
                # failed to add the key value pair into the config object
                continue
            fi

            config_section="$exec_output"
        done <<< "$(echo "$settings" | jq -c ".[]")"

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
            --argjson configSection "$config_section" \
            '. += [$configSection]' \
            <(printf "%s" "$config")
        if [[ "$?" == "0" ]] ; then
            config="$exec_output"
        fi
    done <<< "$(echo "$extra_settings" | jq -c ".[]")"

    # generate the config file content for the external storage backend.
    ini_marshal_config "$config"
}

cinder_unmarshal_storage_external_backend_conf()
{
    local exec_output=""
    local exec_error=""

    local external_backend_conf="${1:-""}"
    local name="${2:-""}"

    local config="$(ini_unmarshal_config "$external_backend_conf")"

    local external_backend="$(jq -c -n '{driverSection: [], extraSettings: []}')"
    
    if ! json_is_array "$config" ; then
        json_get_compact_value "$external_backend" "."
        return 0
    fi

    local section=""
    local attribute=""
    local header=""
    local extra_setting="{}"
    local key=""
    local value=""
    while read -r section ; do
        if [ -z "$section" ] ; then
            continue
        fi

        header="$(json_get_value "$section" ".header")"

        if [[ "$header" == "$name" ]] ; then
            while read -r attribute ; do
                key="$(json_get_value "$attribute" ".key")"
                if [ -z "$key" ] ; then
                    continue
                fi
                if [[ "$key" == "backend_host" \
                    || "$key" == "volume_backend_name" \
                    || "$key" == "volume_driver" ]] ; then
                    # driver section title, field backend_host, field volume_backend_name,
                    # and field volume_driver are controlled fields
                    continue
                fi

                value="$(json_get_value "$attribute" ".value")"

                if _hex_function exec_output exec_error \
                    jq -c \
                    --arg key "$key" \
                    --arg value "$value" \
                    '.driverSection += [{key: $key, value: $value}]' \
                    <(printf "%s" "$external_backend") ; then
                    external_backend="$exec_output"
                fi
            done <<< "$(echo "$section" | jq -c ".attributes[]")"
        else
            if _hex_function exec_output exec_error \
                jq -c -n \
                --arg header "$header" \
                '{sectionHeader: $header, settings: []}' ; then
                extra_setting="$exec_output"
            else
                continue
            fi

            while read -r attribute ; do
                key="$(json_get_value "$attribute" ".key")"
                if [ -z "$key" ] ; then
                    continue
                fi

                value="$(json_get_value "$attribute" ".value")"

                if _hex_function exec_output exec_error \
                    jq -c \
                    --arg key "$key" \
                    --arg value "$value" \
                    '.settings += [{key: $key, value: $value}]' \
                    <(printf "%s" "$extra_setting") ; then
                    extra_setting="$exec_output"
                fi
            done <<< "$(echo "$section" | jq -c ".attributes[]")"

            if _hex_function exec_output exec_error \
                jq -c \
                --argjson extraSetting "$extra_setting" \
                '.extraSettings += [$extraSetting]' \
                <(printf "%s" "$external_backend") ; then
                external_backend="$exec_output"
            fi
        fi
    done <<< "$(echo "$config" | jq -c ".[]")"

    json_get_compact_value "$external_backend" "."
}

cinder_write_storage_external_backend_conf()
{
    local name="${1:-""}"
    local external_backend_conf="${2:-""}"

    if [ -z "$name" ] ; then
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_BACKEND_CONFIG_FAILED"
    fi

    # set the config to /etc/cinder/backends
    # file name format: ext_storage_*.conf
    _hex_function_ret filesystem_write_file "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" "$external_backend_conf"
    if [[ "$?" != "0" ]] ; then
        # Failed to write the external storage backend config file.
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_BACKEND_CONFIG_FAILED"
    fi
}

cinder_get_storage_extra_config_file_unique_name()
{
    # To support multiple backends using the same model,
    # we need to make the extra config file name unique.

    local storage_name="${1:-""}"
    local file_name="${2:-""}"

    if [ -z "$storage_name" ] ; then
        echo -n "$file_name"
        return
    fi

    echo -n "${storage_name}_${file_name}"
}

cinder_marshal_storage_extra_configs_ownership()
{
    local exec_output=""
    local exec_error=""

    local name="${1:-""}"
    local extra_configs="${2:-""}"
    local ownership="{}"

    if [ -z "$name" ] || ! json_is_array "$extra_configs" ; then
        echo -e "$ownership"
        return
    fi

    local ownership="$(jq -c -n \
        --arg storage "$name" \
        '{storage: $storage, extraConfigFiles: []}')"

    local extra_config=""
    local file_name=""
    while read -r extra_config ; do
        file_name="$(json_get_value "$extra_config" ".name")"
        if [ -z "$file_name" ] ; then
            continue
        fi

        file_name="$(cinder_get_storage_extra_config_file_unique_name "$name" "$file_name")"

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
            --arg name "$file_name" \
            '.extraConfigFiles += [{name: $name}]' \
            <(printf "%s" "$ownership")
        if [[ "$?" != "0" ]] ; then
            # failed to add the key value pair into the config object
            continue
        fi

        ownership="$exec_output"
    done <<< "$(echo "$extra_configs" | jq -c ".[]")"

    echo -e "$ownership"
}

cinder_write_storage_extra_configs_ownership()
{
    local exec_output=""
    local exec_error=""

    local file_name="${1:-""}"
    local ownership="${2:-""}"

    if [ -z "$file_name" ] ; then
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_OWNERSHIP_FAILED"
    fi

    if ! is_valid_json "$ownership" ; then
        # The ownership is not a valid JSON string.
        return "$ERROR_JSON_INVALID_JSON"
    fi

    _hex_function exec_output exec_error yq -p=json -o=yaml <(printf "%s" "$ownership")
    if [[ "$?" != "0" ]] ; then
        # The conversion from JSON to YAML failed.
        return "$ERROR_JSON_PARSING_FAILED"
    fi
    _hex_function_ret \
        filesystem_write_file \
        "${CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY}/${file_name}.yaml" \
        "$exec_output"
    if [[ "$?" != "0" ]] ; then
        # Failed to write the ownership file.
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_OWNERSHIP_FAILED"
    fi
}

cinder_read_storage_extra_configs_ownership()
{
    local exec_output=""
    local exec_error=""

    local file_name="${1:-""}"

    if [ ! -f "${CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY}/${file_name}.yaml" ] ; then
        return 0
    fi

    if _hex_function exec_output exec_error \
        yq -p=yaml -o=json \
        "${CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY}/${file_name}.yaml" ; then
        json_get_compact_value "$exec_output" "."
    fi
}

cinder_write_storage_extra_config_file()
{
    local file_name="${1:-""}"
    # base64 encoded file content
    local file_content_base64="${2:-""}"

    if [ -z "$file_name" ] ; then
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_FAILED"
    fi

    local file_content="$(filesystem_decode_base64string "$file_content_base64")"

    # set the config under /etc/cinder/external_storage_extra_configs
    _hex_function_ret filesystem_write_file "${CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY}/${file_name}" "$file_content"
    if [[ "$?" != "0" ]] ; then
        # Failed to write the external storage backend config file.
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_FAILED"
    fi
}

cinder_read_storage_extra_config_file()
{
    local file_name="${1:-""}"

    if [ ! -f "${CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY}/${file_name}" ] ; then
        return 0
    fi

    filesystem_encode_base64string "$(filesystem_read_file \
        "${CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY}/${file_name}")"
}

cinder_apply_storage_creation()
{
    local exec_output=""
    local exec_error=""

    local storage_name="${1:-""}"
    local is_default="${2:-""}"
    local image_use_multipath="${3:-""}"
    local image_enforce_multipath="${4:-""}"

    if [ -z "$storage_name" ] \
        || [[ "$is_default" != "true" && "$is_default" != "false" ]] \
        || [[ "$image_use_multipath" != "true" && "$image_use_multipath" != "false" ]] \
        || [[ "$image_enforce_multipath" != "true" && "$image_enforce_multipath" != "false" ]] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # edit the policy file
    local input_dir="$(MakeTempDir)"
    mkdir -p "${input_dir}/external_storage"
    cp -f "$POLICY_DIR/external_storage/external_storage1_0.yml" "${input_dir}/external_storage/"
    local ext_storage_policy_file="${input_dir}/external_storage/external_storage1_0.yml"

    # storage backends
    _hex_function exec_output exec_error yq '.backends | length' "$ext_storage_policy_file"
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi
    local backend_count_minus_one=$(($(echo -n "$exec_output") - 1))

    local backend_index="0"
    local blank_backend_index=""
    local existing_name=""
    for backend_index in $(seq 0 "$backend_count_minus_one") ; do
        if ! _hex_function exec_output exec_error \
            yq -r ".backends[${backend_index}].name" \
            "$ext_storage_policy_file" ; then
            continue
        fi
        existing_name="$exec_output"
        # An entry whose name is an EXPLICIT null reads back as the
        # four-character string "null", not as blank, so the scan walks past
        # it: the slot is never reused and never dropped, and
        # config_cinder.cpp goes on generating a backend called null from it
        # for good. That is the state #1454's round trip leaves on any node
        # where an external backend was deleted before this fix, and clearing
        # it is what lets such a node heal itself on its next create.
        #
        # The distinction is easy to get backwards, so it was measured on the
        # 1cc with yq v4.45.1: an empty scalar (`- name:`, what the shipped
        # policy carries) and an empty string (`- name: ""`, what
        # policy_ext_storage.cpp writes back when the vector empties) BOTH
        # already read as blank. Only the explicit null does not. (#1454)
        if [ "$existing_name" == "null" ] ; then
            existing_name=""
        fi
        if [ -z "$existing_name" ] ; then
            blank_backend_index="$backend_index"
            break
        fi
    done

    local storage_found="false"
    backend_index="0"
    for backend_index in $(seq 0 "$backend_count_minus_one") ; do
        _hex_function exec_output exec_error yq -r ".backends[${backend_index}].name" "$ext_storage_policy_file"
        if [[ "$?" == "0" && "$exec_output" == "$storage_name" ]] ; then
            storage_found="true"
            break
        fi
    done
    if [[ "$storage_found" == "false" ]] ; then
        _hex_function_ret yq -i ".backends[$((${backend_count_minus_one} + 1))].name = \"${storage_name}\"" "$ext_storage_policy_file"
        if [[ "$?" != "0" ]] ; then
            return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
        fi
    fi

    # remove the blank child
    if [ -n "$blank_backend_index" ] ; then
        if ! _hex_function_ret yq -i \
            "del(.backends[${blank_backend_index}])" \
            "$ext_storage_policy_file" ; then
            return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
        fi
    fi

    # default volume type
    if [[ "$is_default" == "true" ]] ; then
        _hex_function_ret yq -i ".volumeType.default = \"${storage_name}\"" "$ext_storage_policy_file"
        if [[ "$?" != "0" ]] ; then
            return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
        fi
    fi

    # glance volume-backed image use/force multipath
    _hex_function_ret yq -i ".image.multipath.use = ${image_use_multipath}" "$ext_storage_policy_file"
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi
    _hex_function_ret yq -i ".image.multipath.enforce = ${image_enforce_multipath}" "$ext_storage_policy_file"
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # apply configs, and restart services
    $HEX_CFG apply $input_dir
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    return 0
}

# The write end of the device tier registry (#840): put a device tier's name
# into the cinder.storage.tier.%d.name array config_cinder.cpp generates its
# Cinder backend, volume type keep-list entry and readiness wait from. That
# array is translated out of the tiers: sequence in the external storage policy,
# so this edits the policy and applies it -- the same chain
# cinder_apply_storage_creation uses for external backends, which is the only
# existing precedent for a CLI writing an indexed tuning array.
#
# Two deliberate differences from that precedent:
#   - a name already in the sequence is not written again, so re-running the
#     CLI's create cannot grow a second entry for one tier
#   - nothing is applied when nothing changed, because $HEX_CFG apply restarts
#     Cinder; a no-op create must not bounce a live service
#
# The name is NOT validated here. cli_ceph.cpp is the gatekeeper -- an indexed
# tuning array cannot be validated by hex_config, whose cinder CONFIG_MODULE has
# no validate slot and whose validate_tuning_value compares the literal key
# name -- and config_cinder.cpp guards again on the way out. A caller that has
# not been through the CLI is why that second guard exists.
cinder_apply_storage_tier_creation()
{
    local exec_output=""
    local exec_error=""

    local tier_name="${1:-""}"

    if [ -z "$tier_name" ] ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # edit the policy file
    local input_dir="$(MakeTempDir)"
    mkdir -p "${input_dir}/external_storage"
    if ! cp -f "$POLICY_DIR/external_storage/external_storage1_0.yml" "${input_dir}/external_storage/" ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi
    local ext_storage_policy_file="${input_dir}/external_storage/external_storage1_0.yml"

    # How long the sequence is. A read that failed is not "there are no tiers":
    # taking it as zero would append over index 0 and drop an existing tier's
    # backend, so an unreadable policy stops here.
    if ! _hex_function exec_output exec_error yq '.tiers | length' "$ext_storage_policy_file" ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi
    local tier_count="$exec_output"
    if ! echo "$tier_count" | grep -qE '^[0-9]+$' ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # The empty entry an empty list is encoded as (policy_ext_storage.cpp adds
    # one back whenever the vector is empty, because the yml parser needs at
    # least one child) is a slot to write into, not something to append after.
    local tier_index="0"
    local blank_tier_index=""
    local existing_name=""
    for tier_index in $(seq 0 $((tier_count - 1))) ; do
        if ! _hex_function exec_output exec_error \
            yq -r ".tiers[${tier_index}].name" \
            "$ext_storage_policy_file" ; then
            return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
        fi
        existing_name="$exec_output"
        # yq prints a nameless entry as the string "null"
        if [ "$existing_name" == "null" ] ; then
            existing_name=""
        fi
        if [ "$existing_name" == "$tier_name" ] ; then
            # already registered -- and so is its backend
            return 0
        fi
        if [ -z "$existing_name" ] && [ -z "$blank_tier_index" ] ; then
            blank_tier_index="$tier_index"
        fi
    done

    if ! _hex_function_ret yq -i \
        ".tiers[${blank_tier_index:-$tier_count}].name = \"${tier_name}\"" \
        "$ext_storage_policy_file" ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # apply configs, and restart services
    if ! $HEX_CFG apply "$input_dir" ; then
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    return 0
}

cinder_is_volume_type_in_use()
{
    local volume_type="${1:-""}"
    if [ -z "$volume_type" ] ; then
        return 1
    fi

    _hex_function exec_output exec_error $OPENSTACK volume list --all-projects --long -f json
    if [[ "$?" != "0" ]] || ! json_is_array "$exec_output" ; then
        return 0
    fi
    _hex_function exec_output exec_error \
        jq -c "map(select(.Type == \"${volume_type}\")) | length" <(printf "%s" "$exec_output")
    if [[ "$?" != "0" || "$exec_output" != "0" ]] ; then
         # the volume type is in use
        return 0
    fi

    return 1
}

# Every external storage is also a Manila backend and share type of the same
# name. Returns 0 when Manila is disabled or has no share of that type and no
# share server on that backend (<host>@<name>). Otherwise prints why the
# storage cannot be deleted, naming them, and returns 1; also when either list
# cannot be read, since a share left on a deleted backend can never be removed.
cinder_is_storage_manila_free()
{
    local name="${1:-""}"
    if [ -z "$name" ] ; then
        echo -n "field name should not be blank"
        return 1
    fi

    source $HEX_TUN $SETTINGS_TXT manila.enabled
    if [ "x$T_manila_enabled" == "xfalse" ] ; then
        return 0
    fi

    local shares="" servers=""
    shares="$($OPENSTACK share list --all-projects -f json 2>/dev/null)" && json_is_array "$shares" && \
    servers="$($OPENSTACK share server list -f json 2>/dev/null)" && json_is_array "$servers" && \
    shares="$(jq -r --arg n "$name" \
        '[.[] | select(.["Share Type Name"] == $n) | "\(.ID) (\(.Status))"] | join(", ")' \
        <<< "$shares")" && \
    servers="$(jq -r --arg n "$name" \
        '[.[] | select((.Host // "") | endswith("@" + $n)) | "\(.ID) (\(.Status))"] | join(", ")' \
        <<< "$servers")"
    if [ $? -ne 0 ] ; then
        echo -n "Manila shares or share servers of storage ${name} could not be read"
        return 1
    fi

    if [ -n "$shares" ] || [ -n "$servers" ] ; then
        local used="${shares:+shares ${shares}}"
        [ -z "$servers" ] || used+="${used:+; }share servers ${servers}"
        echo -n "storage ${name} is still used by Manila, delete these first: ${used}"
        return 1
    fi

    return 0
}

cinder_set_volume_type_properties()
{
    local exec_output=""
    local exec_error=""

    local storage_name="${1:-""}"
    local properties="${2:-""}"

    # check if the volume type exist
    _hex_function exec_output exec_error $OPENSTACK volume type list -c Name -f json
    if ! is_valid_json "$exec_output" ; then
        return "$ERROR_JSON_INVALID_JSON"
    fi
    
    if ! json_is_array "$exec_output" ; then
        return "$ERROR_JSON_NOT_ARRAY"
    fi

    local volume_type_found="false"
    local volume_type=""
    while read -r volume_type ; do
        if [[ "$(json_get_value "$volume_type" ".Name")" == "$storage_name" ]] ; then
            volume_type_found="true"
            break
        fi
    done <<< "$(echo "$exec_output" | jq -c ".[]")"
    if [[ "$volume_type_found" == "false" ]] ; then
        return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED"
    fi

    # check if the volume type is in use, skip applying changes if in use
    if cinder_is_volume_type_in_use "$storage_name" ; then
        return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED"
    fi

    # compute the difference between the current properties
    # of the volume type and the target properties
    if ! json_is_array "$properties" ; then
        return "$ERROR_JSON_NOT_ARRAY"
    fi

    _hex_function exec_output exec_error $OPENSTACK volume type show "$storage_name" -f json
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED"
    fi
    _hex_function exec_output exec_error jq -c ".properties" <(printf "%s" "$exec_output")
    if [[ "$?" != "0" ]] ; then
        return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED"
    fi
    local current_properties="$exec_output"
    local current_property_key=""
    local current_value=""

    local property=""
    local key=""
    local value=""
    local properties_to_set="[]"
    local property_object="{}"

    while read -r property ; do
        key="$(json_get_value "$property" ".key")"
        value="$(json_get_value "$property" ".value")"

        if [ -z "$value" ] ; then
            continue
        fi

        if _hex_function \
            exec_output \
            exec_error \
            jq -c \
            --arg key "$key" \
            --arg value "$value" \
            '.[$key] = $value' \
            <(printf "%s" "$property_object") ; then
            property_object="$exec_output"
        fi

        current_value="$(json_get_value "$current_properties" ".\"${key}\"")"

        if [[ "$value" != "$current_value" ]] ; then
            _hex_function \
                exec_output \
                exec_error \
                jq -c \
                --arg key "$key" \
                --arg value "$value" \
                '. += [{key: $key, value: $value}]' \
                <(printf "%s" "$properties_to_set")
            if [[ "$?" != "0" ]] ; then
                # failed to add the key value pair into array properties_to_set,
                # skip it silently
                continue
            fi

            properties_to_set="$exec_output"
        fi
    done <<< "$(echo "$properties" | jq -c ".[]")"

    local properties_to_unset="[]"
    while read -r current_property_key ; do
        if [[ "$current_property_key" == "volume_backend_name" ]] ; then
            # we should not remove this property
            continue
        fi

        value="$(json_get_value "$property_object" ".\"${current_property_key}\"")"
        if [ -n "$value" ] ; then
            continue
        fi

        _hex_function \
            exec_output \
            exec_error \
            jq -c \
            --arg key "$current_property_key" \
            '. += [$key]' \
            <(printf "%s" "$properties_to_unset")
        if [[ "$?" != "0" ]] ; then
            # failed to add the key into array properties_to_unset,
            # skip it silently
            continue
        fi

        properties_to_unset="$exec_output"
    done <<< "$(echo "$current_properties" | jq -r "keys[]")"

    # apply changes of volume type properties
    local flag_index="0"
    declare -a unset_flag
    while read -r property ; do
        if [ -z "$property" ] ; then
            continue
        fi

        unset_flag["$flag_index"]="--property"
        flag_index=$(($flag_index + 1))
        unset_flag["$flag_index"]="${property}"
        flag_index=$(($flag_index + 1))
    done <<< "$(echo "$properties_to_unset" | jq -r ".[]")"

    if [[ "$flag_index" != "0" ]] ; then
        _hex_function_ret $OPENSTACK volume type unset "${unset_flag[@]}" "$storage_name"
        if [[ "$?" != "0" ]] ; then
            return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_FAILED"
        fi
    fi

    flag_index="0"
    declare -a set_flag
    while read -r property ; do
        if [ -z "$property" ] ; then
            continue
        fi

        key="$(json_get_value "$property" ".key")"
        value="$(json_get_value "$property" ".value")"

        if [ -z "$key" ] || [ -z "$value" ] ; then
            continue
        fi

        set_flag["$flag_index"]="--property"
        flag_index=$(($flag_index + 1))
        set_flag["$flag_index"]="${key}=${value}"
        flag_index=$(($flag_index + 1))
    done <<< "$(echo "$properties_to_set" | jq -c ".[]")"

    if [[ "$flag_index" != "0" ]] ; then
        _hex_function_ret $OPENSTACK volume type set "${set_flag[@]}" "$storage_name"
        if [[ "$?" != "0" ]] ; then
            return "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_FAILED"
        fi
    fi
}

cinder_get_volume_type_properties()
{
    local exec_output=""
    local exec_error=""

    local storage_name="${1:-""}"
    local driver="${2:-""}"

    local properties="[]"

    # check if the volume type exist
    _hex_function exec_output exec_error $OPENSTACK volume type list -c Name -f json
    if ! is_valid_json "$exec_output" ; then
        json_get_compact_value "$properties" "."
        return 0
    fi

    if ! json_is_array "$exec_output" ; then
        json_get_compact_value "$properties" "."
        return 0
    fi

    local volume_type_found="false"
    local volume_type=""
    while read -r volume_type ; do
        if [[ "$(json_get_value "$volume_type" ".Name")" == "$storage_name" ]] ; then
            volume_type_found="true"
            break
        fi
    done <<< "$(echo "$exec_output" | jq -c ".[]")"
    if [[ "$volume_type_found" == "false" ]] ; then
        json_get_compact_value "$properties" "."
        return 0
    fi

    # get currently applied volume type properties
    _hex_function exec_output exec_error $OPENSTACK volume type show "$storage_name" -f json
    if [[ "$?" != "0" ]] ; then
        json_get_compact_value "$properties" "."
        return 0
    fi
    _hex_function exec_output exec_error jq -c ".properties" <(printf "%s" "$exec_output")
    if [[ "$?" != "0" ]] ; then
        json_get_compact_value "$properties" "."
        return 0
    fi
    local current_properties="$exec_output"

    local current_property_key=""
    local current_property_value=""
    while read -r current_property_key ; do
        if [[ "$current_property_key" == "volume_backend_name" ]] ; then
            # we would ignore this key value pair
            continue
        fi

        current_property_value="$(json_get_value "$current_properties" ".[\"${current_property_key}\"]")"

        if _hex_function exec_output exec_error \
            jq -c \
            --arg key "$current_property_key" \
            --arg value "$current_property_value" \
            '. += [{key: $key, value: $value}]' \
            <(printf "%s" "$properties") ; then
            properties="$exec_output"
        fi
    done <<< "$(echo "$current_properties" | jq -r "keys[]")"

    # get blank volume type from the model
    if [ -z "$driver" ] ; then
        json_get_compact_value "$properties" "."
        return 0
    fi

    local model_file_name="$(cinder_get_model_file_name "$driver")"
    local model_file_path=""
    local user_input_model_file_path="${CINDER_USER_INPUT_MODEL_DIRECTORY}/${model_file_name}.yaml"
    local builtin_model_file_path="${CINDER_BUILTIN_MODEL_DIRECTORY}/${model_file_name}.yaml"
    if [ -f "$user_input_model_file_path" ] ; then
        model_file_path="$user_input_model_file_path"
    elif [ -f "$builtin_model_file_path" ] ; then
        model_file_path="$builtin_model_file_path"
    else
        json_get_compact_value "$properties" "."
        return 0
    fi

    if ! _hex_function exec_output exec_error yq -p=yaml -o=json "$model_file_path" ; then
        json_get_compact_value "$properties" "."
        return 0
    fi
    local model_volume_type_properties="$(json_get_compact_value \
        "$exec_output" \
        ".storage.volumeType.settings")"
    if ! json_is_array "$model_volume_type_properties" ; then
        json_get_compact_value "$properties" "."
        return 0
    fi
    local model_property=""
    local key=""
    while read -r model_property ; do
        key="$(json_get_value "$model_property" ".key")"
        if [ -z "$key" ] ; then
            continue
        fi

        if ! json_has_key "$current_properties" "$key" ; then
            if _hex_function exec_output exec_error \
                jq -c \
                --arg key "$key" \
                '. += [{key: $key, value: ""}]' \
                <(printf "%s" "$properties") ; then
                properties="$exec_output"
            fi
        fi
    done <<< "$(echo "$model_volume_type_properties" | jq -c ".[]")"

    json_get_compact_value "$properties" "."
}

cinder_put_storage()
{
    # input format: {
    #   name: "",
    #   driver: "",
    #   isDefault: true,
    #   storage: {
    #     service: {
    #       driverSection: [
    #         {
    #           key: "",
    #           value: "",
    #         }
    #       ],
    #       extraSettings: [
    #         {
    #           sectionHeader: "",
    #           settings: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #       extraConfigFiles: [
    #         {
    #           name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #           content: "", // base64 encoded file content
    #         },
    #       ],
    #     },
    #     volumeType: {
    #       settings: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #     },
    #     image: {
    #       useMultipath: true,
    #       forceMultipath: true,
    #     },
    #   },
    # }
    #
    # stdout format: {
    #   message: "",
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""
    local ret=""

    # process inputs
    local input="${1:-""}"
    
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local name="$(cinder_get_storage_name "$(json_get_value "$input" ".name")")"
    if [ -z "$name" ] ; then
        # The field name is required. Field name is also the ID of this put operation.
        jq -c -n \
            '{message: "field name should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    if [[ "$name" == "__DEFAULT__" \
        || "$name" == "CubeStorage" \
        || "$name" == "cube" \
        || "$name" == "ceph" ]] ; then
        # The value of field name is reserved.
        jq -c -n \
            --arg message "name ${name} is reserved" \
            '{message: $message}' \
            >&2
        return 1
    fi

    if [ -f "/etc/settings.cluster.json" ] ; then
        local cluster_settings=""
        _hex_function exec_output exec_error jq -c "." "/etc/settings.cluster.json"
        if [[ "$?" == "0" ]] ; then
            cluster_settings="$exec_output"
            _hex_function exec_output exec_error jq -r "keys[]" "/etc/settings.cluster.json"
            if [[ "$?" == "0" ]] ; then
                local nodes=($exec_output)
                local node=""
                for node in "${nodes[@]}" ; do
                    if [[ "$name" == "$node" ]] ; then
                        # The value of field name is reserved.
                        jq -c -n \
                            --arg message "name ${name} is reserved" \
                            '{message: $message}' \
                            >&2
                        return 1
                    fi
                done
            fi
        fi
    fi

    if [[ "$name" == *"-pool" || "$name" == *"-ssd" ]] ; then
        # The value of field name is reserved.
        jq -c -n \
            --arg message "name ${name} is reserved" \
            '{message: $message}' \
            >&2
        return 1
    fi

    local driver="$(json_get_value "$input" ".driver")"
    if [ -z "$driver" ] ; then
        # The field driver is required.
        jq -c -n \
            '{message: "field driver should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # set the configs
    local storage="$(json_get_compact_value "$input" ".storage")"
    if [ -z "$storage" ] ; then
        # The field storage is required.
        jq -c -n \
            '{message: "field storage should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    local external_backend="$(json_get_compact_value "$storage" ".service")"
    local extra_configs="$(json_get_compact_value "$external_backend" ".extraConfigFiles")"
    if ! json_is_array "$extra_configs" ; then
        # The field extraConfigFiles is not an array.
        jq -c -n \
            '{message: "field extraConfigFiles should be an array"}' \
            >&2
        return "$ERROR_JSON_NOT_ARRAY"
    fi

    # a new storage takes over the service record <name>@<name> an earlier
    # storage of that name left; a disabled one would keep the new backend out
    # of scheduling, so drop it and let the backend register afresh (#2314)
    if [ ! -f "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" ] \
        && is_control_node \
        && cinder_is_volume_service_disabled "${name}@${name}" ; then
        if ! cinder_remove_volume_service "${name}@${name}" ; then
            log_warning "disabled cinder-volume service ${name}@${name} left by an earlier storage ${name} not removed"
        fi
    fi

    # set the storage config
    local external_backend_conf=""
    external_backend_conf="$(cinder_marshal_storage_external_backend_conf "$external_backend" "$name" "$driver")"
    ret="$?"
    if [[ "$ret" == "$ERROR_JSON_INVALID_JSON" ]] ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_JSON_NOT_ARRAY" ]] ; then
        jq -c -n \
            '{message: "a field should be an array"}' \
            >&2
        return "$ret"
    fi

    _hex_function_ret cinder_write_storage_external_backend_conf "$name" "$external_backend_conf"
    ret="$?"
    if [[ "$ret" != "0" ]] ; then
        jq -c -n \
            '{message: "failed to write the storage config file"}' \
            >&2
        return "$ERROR_CINDER_WRITE_EXT_STORAGE_BACKEND_CONFIG_FAILED"
    fi

    # set the extra config files ownership
    # We write the ownership file first in case writing extra config files fail.
    local storage_extra_configs_ownership="$(cinder_marshal_storage_extra_configs_ownership "$name" "$extra_configs")"
    _hex_function_ret cinder_write_storage_extra_configs_ownership "$name" "$storage_extra_configs_ownership"
    ret="$?"
    if [[ "$ret" == "$ERROR_JSON_INVALID_JSON" ]] ; then
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_JSON_PARSING_FAILED" ]] ; then
        jq -c -n \
            '{message: "failed to convert the input JSON to YAML"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_OWNERSHIP_FAILED" ]] ; then
        jq -c -n \
            '{message: "failed to write the extra config ownership file"}' \
            >&2
        return "$ret"
    fi

    # set the extra configs
    local extra_config=""
    local file_name=""
    local file_content_base64=""
    while read -r extra_config ; do
        file_name="$(json_get_value "$extra_config" ".name")"
        if [ -z "$file_name" ] ; then
            continue
        fi

        file_name="$(cinder_get_storage_extra_config_file_unique_name "$name" "$file_name")"
        file_content_base64="$(json_get_value "$extra_config" ".content")"

        _hex_function_ret cinder_write_storage_extra_config_file "$file_name" "$file_content_base64"
        ret="$?"
        if [[ "$ret" != "0" ]] ; then
            jq -c -n \
                '{message: "failed to write the storage extra config files"}' \
                >&2
            return "$ERROR_CINDER_WRITE_EXT_STORAGE_EXTRA_CONFIG_FAILED"
        fi
    done <<< "$(echo "$extra_configs" | jq -c ".[]")"

    # apply changes
    local is_default="$(json_get_value "$input" ".isDefault")"
    if [[ "$is_default" != "true" ]] ; then
        is_default="false"
    fi
    local image_use_multipath="$(json_get_value "$storage" ".image.useMultipath")"
    if [[ "$image_use_multipath" != "true" ]] ; then
        image_use_multipath="false"
    fi
    local image_force_multipath="$(json_get_value "$storage" ".image.forceMultipath")"
    if [[ "$image_force_multipath" != "true" ]] ; then
        image_force_multipath="false"
    fi
    _hex_function_ret \
        cinder_apply_storage_creation \
        "$name" \
        "$is_default" \
        "$image_use_multipath" \
        "$image_force_multipath"
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            '{message: "failed to apply the storage config"}' \
            >&2
        return "$ERROR_CINDER_APPLY_EXT_STORAGE_FAILED"
    fi

    # set volume type properties
    local volume_type_settings="$(json_get_compact_value "$storage" ".volumeType.settings")"
    cinder_set_volume_type_properties "$name" "$volume_type_settings"
    ret="$?"
    local message="storage ${name} created"
    if [[ "$ret" == "$ERROR_JSON_INVALID_JSON" ]] ; then
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_JSON_NOT_ARRAY" ]] ; then
        jq -c -n \
            '{message: "a field should be an array"}' \
            >&2
        return "$ret"
    elif [[ "$ret" == "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_IGNORED" ]] ; then
        message+=", volume type properties ignored"
    elif [[ "$ret" == "$ERROR_CINDER_APPLY_VOLUME_TYPE_PROPERTIES_FAILED" ]] ; then
        message+=", volume type properties failed to apply"
    fi

    jq -c -n \
        --arg message "$message" \
        '{message: $message}'
}

cinder_get_builtin_storage_basic_info()
{
    local volume_type_default="${1:-""}"

    jq -c -n \
        --arg volumeTypeDefault "$volume_type_default" \
        '{
name: "CubeStorage",
driver: "cinder.volume.drivers.rbd.RBDDriver",
vendor: "Bigstack",
model: "CubeCOS",
isDefault: $volumeTypeDefault | test("CubeStorage"),
isBuiltin: true,
updateTime: "1970-01-01T00:00:00Z"
}'
}

cinder_get_builtin_storage()
{
    local volume_type_default="${1:-""}"

    jq -c -n \
        --argjson basicInfo "$(cinder_get_builtin_storage_basic_info "$volume_type_default")" \
        '$basicInfo + {
storage: {
    service: {
        driverSection: [],
        extraSettings: [],
        extraConfigFiles: []
    },
    volumeType: {
        settings: []
    },
    image: {
        useMultipath: false,
        forceMultipath: false
    }
}}'
}

cinder_get_storage_basic_info()
{
    local exec_output=""
    local exec_error=""

    local file_name="${1:-""}"
    local volume_type_default="${2:-""}"

    if [ ! -f "$file_name" ] ; then
        jq -c -n \
        '{
name: "",
driver: "",
vendor: "",
model: "",
isDefault: false,
isBuiltin: false,
updateTime: "1970-01-01T00:00:00Z"
}'
        return 0
    fi

    local name="${file_name#"${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_"}"
    name="${name%".conf"}"

    local driver="$(ini_read_value "$file_name" "$name" "volume_driver")"

    local vendor=""
    local model=""
    local model_file_name="$(cinder_get_model_file_name "$driver")"
    local model_file_path="${CINDER_USER_INPUT_MODEL_DIRECTORY}/${model_file_name}.yaml"
    if [ ! -f "$model_file_path" ] ; then
        # if not found in user input models, try built-in models
        model_file_path="${CINDER_BUILTIN_MODEL_DIRECTORY}/${model_file_name}.yaml"
    fi
    if [ -f "$model_file_path" ] ; then
        _hex_function exec_output exec_error yq -r ".vendor" "$model_file_path"
        if [[ "$?" == "0" ]] ; then
            vendor="$exec_output"
        fi

        _hex_function exec_output exec_error yq -r ".type" "$model_file_path"
        if [[ "$?" == "0" ]] ; then
            model="$exec_output"
        fi
    fi

    local update_time="$(date --utc -r "$file_name" +"%Y-%m-%dT%H:%M:%SZ")"

    jq -c -n \
        --arg name "$name" \
        --arg driver "$driver" \
        --arg vendor "$vendor" \
        --arg model "$model" \
        --arg volumeTypeDefault "$volume_type_default" \
        --arg updateTime "$update_time" \
        '{
name: $name,
driver: $driver,
vendor: $vendor,
model: $model,
isDefault: $volumeTypeDefault | test($name),
isBuiltin: false,
updateTime: $updateTime
}'
}

cinder_get_storage()
{
    # input format: {
    #   name: "",
    # }
    #
    # stdout format: {
    #   name: "",
    #   driver: "",
    #   vendor: "",
    #   model: "",
    #   isDefault: true,
    #   isBuiltin: false,
    #   updateTime: "", // RFC 7493, Section 4.3 (ISO 8601 / RFC 3339)
    #   storage: {
    #     service: {
    #       driverSection: [
    #         {
    #           key: "",
    #           value: "",
    #         }
    #       ],
    #       extraSettings: [
    #         {
    #           sectionHeader: "",
    #           settings: [
    #             {
    #               key: "",
    #               value: "",
    #             },
    #           ],
    #         },
    #       ],
    #       extraConfigFiles: [
    #         {
    #           name: "", // name = test.conf => file path = /etc/cinder/external_storage_extra_configs/test.conf
    #           content: "", // base64 encoded file content
    #         },
    #       ],
    #     },
    #     volumeType: {
    #       settings: [
    #         {
    #           key: "",
    #           value: "",
    #         },
    #       ],
    #     },
    #     image: {
    #       useMultipath: true,
    #       forceMultipath: true,
    #     },
    #   },
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""

    local input="${1:-""}"
    local output="{}"

    # process inputs
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local name="$(json_get_value "$input" ".name")"
    if [ -z "$name" ] ; then
        # The field name is required.
        jq -c -n \
            '{message: "field name should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # return the builtin storage info if name == "CubeStorage"
    local volume_type_default="$(ini_read_value "$SETTINGS_TXT" "" "cinder.storage.volumeType.default")"
    if [[ "$name" == "CubeStorage" ]] ; then
        cinder_get_builtin_storage "$volume_type_default"
        return 0
    fi

    # check if the storage exists
    if [ ! -f "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" ] ; then
        jq -c -n \
            --arg message "storage ${name} does not exist" \
            '{message: $message}' \
            >&2
        return 1
    fi

    # parse basic infos
    _hex_function exec_output exec_error \
        jq -c \
        --argjson storageBasicInfo "$(cinder_get_storage_basic_info \
            "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" \
            "$volume_type_default")" \
        '. + $storageBasicInfo' \
        <(printf "%s" "$output")
    if [[ "$?" != "0" ]] ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    # parse the storage config
    local external_backend_conf="$(filesystem_read_file \
        "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf")"
    local external_backend="$(cinder_unmarshal_storage_external_backend_conf \
        "$external_backend_conf" \
        "$name")"
    if ! _hex_function exec_output exec_error \
        jq -c \
        --argjson externalBackend "$external_backend" \
        '.storage.service = $externalBackend' \
        <(printf "%s" "$output") ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    # parse the extra configs
    local storage_extra_configs_ownership="$(cinder_read_storage_extra_configs_ownership "$name")"
    if ! json_is_array "$(json_get_compact_value \
        "$storage_extra_configs_ownership" \
        ".extraConfigFiles")" ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi

    if ! _hex_function exec_output exec_error \
        jq -c \
        '.storage.service.extraConfigFiles = []' \
        <(printf "%s" "$output") ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    local extra_config=""
    local file_name=""
    while read -r extra_config ; do
        file_name="$(json_get_value "$extra_config" ".name")"
        if [ -z "$file_name" ] ; then
            continue
        fi

        if ! _hex_function exec_output exec_error \
            jq -c \
            --arg fileName "$file_name" \
            --arg fileContent "$(cinder_read_storage_extra_config_file "$file_name")" \
            '.storage.service.extraConfigFiles += [{
name: $fileName,
content: $fileContent
}]' \
            <(printf "%s" "$output") ; then
            jq -c -n '{message: "failed to retrieve storage infos"}' >&2
            return 1
        fi
        output="$exec_output"
    done <<< "$(echo "$storage_extra_configs_ownership" | jq -c ".extraConfigFiles[]")"

    # parse volume-backed image multipath settings
    local image_use_multipath="$(ini_read_value "$SETTINGS_TXT" "" "glance.cinder.useMultipath")"
    local image_force_multipath="$(ini_read_value "$SETTINGS_TXT" "" "glance.cinder.enforceMultipath")"
    if ! _hex_function exec_output exec_error \
        jq -c \
        --arg useMultipath "$image_use_multipath" \
        '.storage.image.useMultipath = ($useMultipath | test("true"))' \
        <(printf "%s" "$output") ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"
    if ! _hex_function exec_output exec_error \
        jq -c \
        --arg forceMultipath "$image_force_multipath" \
        '.storage.image.forceMultipath = ($forceMultipath | test("true"))' \
        <(printf "%s" "$output") ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    # parse volume type properties
    local volume_type_properties="$(cinder_get_volume_type_properties \
        "$name" \
        "$(json_get_value "$output" ".driver")")"
    if ! json_is_array "$volume_type_properties" ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    if ! _hex_function exec_output exec_error \
        jq -c \
        --argjson volumeTypeProperties "$volume_type_properties" \
        '.storage.volumeType.settings = $volumeTypeProperties' \
        <(printf "%s" "$output"); then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    # output
    json_get_compact_value "$output" "."
}

cinder_get_storages()
{
    # stdout format: [
    #   {
    #     name: "",
    #     driver: "",
    #     vendor: "",
    #     model: "",
    #     isDefault: true,
    #     isBuiltin: false,
    #     updateTime: "", // RFC 7493, Section 4.3 (ISO 8601 / RFC 3339)
    #   },
    # ]
    #
    # stderr format: {
    #   message: "",
    # }

    local exec_output=""
    local exec_error=""

    local output="[]"

    # collect the basic infos of the builtin storage
    local volume_type_default="$(ini_read_value "$SETTINGS_TXT" "" "cinder.storage.volumeType.default")"
    _hex_function exec_output exec_error \
        jq -c \
        --argjson builtinStorageBasicInfo "$(cinder_get_builtin_storage_basic_info "$volume_type_default")" \
        '. += [$builtinStorageBasicInfo]' \
        <(printf "%s" "$output")
    if [[ "$?" != "0" ]] ; then
        jq -c -n '{message: "failed to retrieve storage infos"}' >&2
        return 1
    fi
    output="$exec_output"

    # collect the basic infos of user input storages
    local file=""
    for file in "$CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY"/* ; do
        if [ ! -f "$file" ] ; then
            continue
        fi
        if [[ ! "$file" =~ ^"${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_".*".conf"$ ]] ; then
            continue
        fi

        _hex_function exec_output exec_error \
            jq -c \
            --argjson storageBasicInfo "$(cinder_get_storage_basic_info "$file" "$volume_type_default")" \
            '. += [$storageBasicInfo]' \
            <(printf "%s" "$output")
        if [[ "$?" != "0" ]] ; then
            jq -c -n '{message: "failed to retrieve storage infos"}' >&2
            return 1
        fi
        output="$exec_output"
    done

    # output
    json_get_compact_value "$output" "."
}

cinder_apply_storage_deletion()
{
    local exec_output=""
    local exec_error=""

    local storage_name="${1:-""}"

    if [ -z "$storage_name" ] ; then
        return 0
    fi

    # edit the policy file
    local input_dir="$(MakeTempDir)"
    mkdir -p "${input_dir}/external_storage"
    if ! cp -f "$POLICY_DIR/external_storage/external_storage1_0.yml" "${input_dir}/external_storage/" ; then
        return 1
    fi
    local ext_storage_policy_file="${input_dir}/external_storage/external_storage1_0.yml"

    # storage backends
    #
    # Edited in place with `yq -i`, NOT by round-tripping the whole document
    # through `yq -p=yaml -o=json` -> jq -> `yq -p=json -o=yaml` (#1454). That
    # round trip re-serialises every node, so keys this function was never
    # asked to touch come back changed. Measured on the 1cc: `version: 1.0`
    # came back as `version: 1`, the `---` header and the file's own comment
    # were gone, and the empty-list placeholder `- name:` came back as
    # `- name: null` -- which HexYmlParseString reads as the four-character
    # string "null", putting a backend called null into enabled_backends,
    # permanently down. Since #840 the same document also carries tiers:,
    # whose placeholder rides the round trip with no rescue path at all.
    #
    # The name is compared in the shell rather than spliced into a jq filter,
    # so a backend name holding a quote is data rather than filter syntax. It
    # can hold one: `hex_config commit <settings>` writes this array without
    # passing through the CLI's name guard.
    #
    # Unlike cinder_apply_storage_tier_deletion, which stops at the first
    # match, EVERY entry carrying the name is removed -- that is what the jq
    # filter this replaces did, and a duplicate the CLI cannot create is one
    # `hex_config commit <settings>` can.
    # The round trip this replaces checked the shape with `json_is_array` and
    # refused a policy whose backends: was not a sequence. Keep that refusal:
    # a length that parses as a number is NOT the same check. Measured on the
    # 1cc (yq v4.45.1), `.backends | length` answers a mapping with its key
    # count, the string "hello" with 5, and a missing key with 0 -- all rc 0,
    # so all three would walk past a digits-only test, delete nothing, and
    # still reach $HEX_CFG apply. The tag is unambiguous.
    if ! _hex_function exec_output exec_error yq -r '.backends | tag' "$ext_storage_policy_file" ; then
        return 1
    fi
    if [ "$exec_output" != "!!seq" ] ; then
        return 1
    fi

    if ! _hex_function exec_output exec_error yq '.backends | length' "$ext_storage_policy_file" ; then
        return 1
    fi
    local backend_count="$exec_output"
    if ! echo "$backend_count" | grep -qE '^[0-9]+$' ; then
        return 1
    fi

    local backend_index="0"
    local matched_indexes=""
    local existing_name=""
    for backend_index in $(seq 0 $((backend_count - 1))) ; do
        if ! _hex_function exec_output exec_error \
            yq -r ".backends[${backend_index}].name" \
            "$ext_storage_policy_file" ; then
            return 1
        fi
        existing_name="$exec_output"
        if [ "$existing_name" == "$storage_name" ] ; then
            # highest index first, so deleting one does not shift the ones
            # still to be deleted
            matched_indexes="${backend_index} ${matched_indexes}"
        fi
    done

    local removed="0"
    for backend_index in $matched_indexes ; do
        if ! _hex_function_ret yq -i "del(.backends[${backend_index}])" "$ext_storage_policy_file" ; then
            return 1
        fi
        removed=$((removed + 1))
    done

    # the yml parser needs at least one child, so an emptied list keeps a blank
    # entry -- the same one policy_ext_storage.cpp writes back when its vector
    # is empty
    if [ "$removed" -gt 0 ] && [ "$removed" -ge "$backend_count" ] ; then
        if ! _hex_function_ret yq -i '.backends[0].name = ""' "$ext_storage_policy_file" ; then
            return 1
        fi
    fi

    # default volume type
    local volume_type_default=""
    local new_volume_type_default=""
    if ! _hex_function exec_output exec_error \
        yq -r ".volumeType.default" "$ext_storage_policy_file" ; then
        return 1
    fi
    volume_type_default="$exec_output"
    if [[ "$volume_type_default" == "$storage_name" ]] ; then
        new_volume_type_default="CubeStorage"
    else
        new_volume_type_default="$volume_type_default"
    fi
    if ! _hex_function exec_output exec_error \
        yq -i \
        ".volumeType.default = \"${new_volume_type_default}\"" \
        "$ext_storage_policy_file" ; then
        return 1
    fi

    # apply configs, and restart services
    if ! $HEX_CFG apply "$input_dir" ; then
        return 1
    fi

    return 0
}

# The other half of the write end (#840): take a device tier out of the
# cinder.storage.tier.%d.name array, which is what makes its Cinder backend
# stop being generated.
#
# Ordering matters to the caller, not here: ceph_device_tier_delete runs this
# before it deletes the volume type and the pool, so that Cinder stops
# advertising a store that is about to go rather than pointing at one that
# already went.
#
# Deliberately NOT written the way cinder_apply_storage_deletion writes the
# backends array. That one round-trips the whole policy through
# `yq -p=yaml -o=json` -> jq -> `yq -p=json -o=yaml`, which rewrites every
# other key on the way past. Measured on the 1cc: `version: 1.0` comes back as
# `version: 1`, and the empty placeholder `- name:` comes back as
# `- name: null` -- which HexYmlParseString then reads as the four-character
# string "null", putting a backend called null into enabled_backends. Editing
# in place with `yq -i`, the way cinder_apply_storage_creation does, touches
# only the node named.
#
# The name is compared in the shell rather than inside a jq filter, so a
# registry entry holding a quote is data. It can: every other writer of this
# array -- the policy chain, and `hex_config commit <settings>` -- writes it
# without passing through cli_ceph.cpp's name guard.
cinder_apply_storage_tier_deletion()
{
    local exec_output=""
    local exec_error=""

    local tier_name="${1:-""}"

    if [ -z "$tier_name" ] ; then
        return 1
    fi

    # edit the policy file
    local input_dir="$(MakeTempDir)"
    mkdir -p "${input_dir}/external_storage"
    if ! cp -f "$POLICY_DIR/external_storage/external_storage1_0.yml" "${input_dir}/external_storage/" ; then
        return 1
    fi
    local ext_storage_policy_file="${input_dir}/external_storage/external_storage1_0.yml"

    if ! _hex_function exec_output exec_error yq '.tiers | length' "$ext_storage_policy_file" ; then
        return 1
    fi
    local tier_count="$exec_output"
    if ! echo "$tier_count" | grep -qE '^[0-9]+$' ; then
        return 1
    fi

    local tier_index="0"
    local found_index=""
    local existing_name=""
    for tier_index in $(seq 0 $((tier_count - 1))) ; do
        if ! _hex_function exec_output exec_error \
            yq -r ".tiers[${tier_index}].name" \
            "$ext_storage_policy_file" ; then
            return 1
        fi
        existing_name="$exec_output"
        if [ "$existing_name" == "$tier_name" ] ; then
            found_index="$tier_index"
            break
        fi
    done

    # Not registered. Said plainly rather than applied anyway: $HEX_CFG apply
    # restarts Cinder, and ceph_device_tier_delete calls this unconditionally --
    # including for a tier that never got as far as being registered.
    if [ -z "$found_index" ] ; then
        return 0
    fi

    if ! _hex_function_ret yq -i "del(.tiers[${found_index}])" "$ext_storage_policy_file" ; then
        return 1
    fi

    # the yml parser needs at least one child, so an emptied list keeps a blank
    # entry -- the same one policy_ext_storage.cpp writes back when its vector
    # is empty
    if [ "$tier_count" -le 1 ] ; then
        if ! _hex_function_ret yq -i '.tiers[0].name = ""' "$ext_storage_policy_file" ; then
            return 1
        fi
    fi

    # apply configs, and restart services
    if ! $HEX_CFG apply "$input_dir" ; then
        return 1
    fi

    return 0
}

# Print the mount directory name, under $CINDER_NFS_MOUNT_POINT_BASE, of every
# share of the backend whose ext_storage_<name>.conf is given -- nothing for a
# backend without nfs_shares_config. The name is the one cinder's NFS driver
# mounts at (os-brick RemoteFsClient.get_hash_str): the md5 of the share
# address, the first field of a non-blank, non-comment line of the shares file.
cinder_get_storage_nfs_mount_hashes()
{
    local conf_file="${1:-""}"
    local shares_file=""
    local share=""
    local rest=""

    if [ ! -f "$conf_file" ] ; then
        return 0
    fi
    shares_file="$(sed -n 's/^[[:space:]]*nfs_shares_config[[:space:]]*=[[:space:]]*//p' "$conf_file" | head -1 | sed 's/[[:space:]]*$//')"
    if [ -z "$shares_file" ] || [ ! -f "$shares_file" ] ; then
        return 0
    fi

    while read -r share rest ; do
        if [ -z "$share" ] || [[ "$share" == "#"* ]] ; then
            continue
        fi
        printf "%s" "$share" | md5sum | cut -d' ' -f1
    done < "$shares_file"
}

# Read from /proc/mounts, not by mountpoint(1): that stats the directory, and a
# stat of a hard mount whose server is gone blocks.
cinder_is_nfs_mounted()
{
    awk -v d="${1:-""}" '$2 == d {f=1} END {exit !f}' /proc/mounts
}

# Unmount the NFS shares a deleted backend left under
# $CINDER_NFS_MOUNT_POINT_BASE on this node (#2009) -- cinder's NFS driver
# mounts a share when its backend starts and never unmounts it, so the hard
# mount outlived the backend and hung df/node-exporter once its server went.
# Arguments are mount directory names (md5 hashes), nothing else is accepted.
# A mount whose server still answers is unmounted plainly; if that fails
# because something still uses it, it is LEFT mounted -- never detached from
# under a live user. Only a mount that no longer answers statfs (stale file
# handle, server gone) is detached lazily: nothing can use it anyway, and a
# plain umount of it would block. Every call is bounded. Returns 1 if any
# mount is left behind.
cinder_unmount_nfs_mounts()
{
    local hash=""
    local mount_dir=""
    local ret=0

    for hash in "$@" ; do
        if ! [[ "$hash" =~ ^[0-9a-f]{32}$ ]] ; then
            continue
        fi
        mount_dir="${CINDER_NFS_MOUNT_POINT_BASE}/${hash}"

        if cinder_is_nfs_mounted "$mount_dir" ; then
            if ! timeout -k 5 10 stat -f "$mount_dir" >/dev/null 2>&1 ; then
                log_warning "${mount_dir} does not answer (stale or server gone), detaching it lazily"
                # -c: no canonicalizing, which would stat the dead path
                timeout -k 5 30 umount -l -c "$mount_dir"
                if cinder_is_nfs_mounted "$mount_dir" ; then
                    log_warning "${mount_dir} could not be detached, left mounted"
                    ret=1
                    continue
                fi
            elif ! timeout -k 5 60 umount "$mount_dir" ; then
                log_warning "${mount_dir} is busy, left mounted"
                ret=1
                continue
            fi
        fi

        # only once it is no longer mounted, and only if empty
        if [ -d "$mount_dir" ] && ! cinder_is_nfs_mounted "$mount_dir" ; then
            rmdir "$mount_dir" 2>/dev/null
        fi
    done

    return "$ret"
}

cinder_delete_storage()
{
    # input format: {
    #   name: "",
    # }
    #
    # stdout format: {
    #   message: "",
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    # process inputs
    local input="${1:-""}"
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local name="$(json_get_value "$input" ".name")"
    if [ -z "$name" ] ; then
        # The field name is required.
        jq -c -n \
            '{message: "field name should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # check if the volume type is in use
    if cinder_is_volume_type_in_use "$name" ; then
        jq -c -n \
            --arg message "volume type ${name} is still in use" \
            '{message: $message}' \
            >&2
        return 1
    fi

    # check if Manila still uses it
    local manila_reason=""
    if ! manila_reason="$(cinder_is_storage_manila_free "$name")" ; then
        jq -c -n \
            --arg message "$manila_reason" \
            '{message: $message}' \
            >&2
        return 1
    fi

    # delete the volume type
    _hex_function_ret $OPENSTACK volume type delete "$name"

    # the NFS shares this backend mounted (#2009), read while its conf and
    # shares file are still there; a share another backend still lists stays
    local nfs_mount_hashes=""
    local storage_conf=""
    local other_hashes=""
    local hash=""
    for hash in $(cinder_get_storage_nfs_mount_hashes \
        "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" | sort -u) ; do
        nfs_mount_hashes+="${hash} "
    done
    if [ -n "$nfs_mount_hashes" ] ; then
        for storage_conf in "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}"/ext_storage_*.conf ; do
            if [ "$storage_conf" == "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" ] ; then
                continue
            fi
            other_hashes+=" $(cinder_get_storage_nfs_mount_hashes "$storage_conf" | xargs) "
        done
        local kept_hashes=""
        for hash in $nfs_mount_hashes ; do
            if [[ " $other_hashes " != *" $hash "* ]] ; then
                kept_hashes+="${hash} "
            fi
        done
        nfs_mount_hashes="$kept_hashes"
    fi

    # delete extra configs and the ownership file
    local storage_extra_configs_ownership="$(cinder_read_storage_extra_configs_ownership "$name")"
    if ! json_is_array "$(json_get_compact_value \
        "$storage_extra_configs_ownership" \
        ".extraConfigFiles")" ; then
        jq -c -n \
            --arg message "failed to delete storage ${name}" \
            '{message: $message}' \
            >&2
        return 2
    fi

    local extra_config=""
    local file_name=""
    while read -r extra_config ; do
        file_name="$(json_get_value "$extra_config" ".name")"
        if [ -z "$file_name" ] ; then
            continue
        fi

        if [ -f "${CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY}/${file_name}" ] ; then
            rm -f "${CINDER_STORAGE_EXTRA_CONFIGS_DIRECTORY}/${file_name}"
        fi
    done <<< "$(echo "$storage_extra_configs_ownership" | jq -c ".extraConfigFiles[]")"
    if [ -f "${CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY}/${name}.yaml" ] ; then
        rm -f "${CINDER_STORAGE_EXTRA_CONFIGS_OWNERSHIP_DIRECTORY}/${name}.yaml"
    fi

    # delete the storage config
    if [ -f "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" ] ; then
        rm -f "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf"
    fi

    # apply changes
    if ! cinder_apply_storage_deletion "$name" ; then
        jq -c -n \
            --arg message "failed to delete storage ${name}" \
            '{message: $message}' \
            >&2
        return 2
    fi

    # its service record is <name>@<name>; a re-create under the same name
    # reuses a record left behind, and never comes up if it is disabled (#2314)
    if is_control_node ; then
        if ! cinder_remove_volume_service "${name}@${name}" ; then
            log_warning "cinder-volume service ${name}@${name} of deleted storage ${name} not removed"
        fi
    fi

    # The backend is out of cinder now: unmount its shares on every control
    # node, each bounded, and an unreachable one skipped rather than waited on.
    # Best effort -- the backend is already deleted, so a mount left behind is
    # logged, not reported as a failed delete.
    if [ -n "$nfs_mount_hashes" ] ; then
        local node=""
        local nodes=("${CUBE_NODE_CONTROL_HOSTNAMES[@]}")
        if [ "${#nodes[@]}" -eq 0 ] ; then
            nodes=("$HOSTNAME")
        fi
        for node in "${nodes[@]}" ; do
            if [ "$node" == "$HOSTNAME" ] ; then
                if ! cinder_unmount_nfs_mounts $nfs_mount_hashes >/dev/null 2>&1 ; then
                    log_warning "${node}: NFS unmount for storage ${name} incomplete: ${nfs_mount_hashes}"
                fi
            elif is_sshable "$node" ; then
                timeout -k 5 120 ssh -o ConnectTimeout=5 -o BatchMode=yes -o LogLevel=quiet \
                    "root@${node}" "$HEX_SDK cinder_unmount_nfs_mounts $nfs_mount_hashes" \
                    </dev/null >/dev/null 2>&1
                local unmount_ret="$?"
                if [ "$unmount_ret" != "0" ] ; then
                    log_warning "${node}: NFS unmount for storage ${name} incomplete (rc=${unmount_ret}): ${nfs_mount_hashes}"
                fi
            else
                log_warning "${node} not sshable, NFS mounts of storage ${name} not unmounted there: ${nfs_mount_hashes}"
            fi
        done
    fi

    jq -c -n \
        --arg message "storage ${name} deleted" \
        '{message: $message}'
}

# "share <id> <host>" and "server <id> <host> <share network>" lines for what
# Manila has on storage <name>; fails when either list cannot be read
_cinder_storage_manila_rows()
{
    local name="$1"
    local shares="" servers=""
    shares="$($OPENSTACK share list --all-projects -f json 2>/dev/null </dev/null)" && json_is_array "$shares" && \
    servers="$($OPENSTACK share server list -f json 2>/dev/null </dev/null)" && json_is_array "$servers" && \
    jq -r --arg n "$name" \
        '.[] | select(.["Share Type Name"] == $n) | "share \(.ID) \(.Host // "-")"' <<< "$shares" && \
    jq -r --arg n "$name" \
        '.[] | select((.Host // "") | endswith("@" + $n)) | "server \(.ID) \(.Host) \(.["Share Network ID"] // "-")"' <<< "$servers"
}

# move the share instances of share <id> (share) or share server <id> (server)
# from host <from> to <to>; only that row, and only while it is still at <from>
_cinder_manila_set_host()
{
    local kind="$1" id="$2" from="$3" to="$4"
    if [[ ! "$id" =~ ^[0-9a-f-]{36}$ || ! "$from" =~ ^[A-Za-z0-9._@#-]+$ || ! "$to" =~ ^[A-Za-z0-9._@#-]+$ ]] ; then
        return 1
    fi

    local sql="UPDATE share_servers SET host='${to}' WHERE id='${id}'"
    [ "$kind" != "share" ] || sql="UPDATE share_instances SET host='${to}' WHERE share_id='${id}'"
    $MYSQL -u root -D manila -e "${sql} AND host='${from}' AND deleted='False'" </dev/null
}

# Delete what Manila still has on an external storage that is already deleted:
# its shares, share servers and share type. Nothing serves <host>@<name> any
# more, so each is first moved to <host>@generic, which every manila-share node
# serves with the same driver, and then deleted through Manila. Share networks
# are only listed: they are not tied to a backend.
cinder_clean_storage_manila()
{
    local name="${1:-""}"
    if [[ ! "$name" =~ ^[A-Za-z0-9_-]+$ ]] || [ "$name" == "generic" ] || [ "$name" == "CubeStorage" ] || [ "$name" == "tenant_share_type" ] ; then
        echo "storage name [${name}] cannot be cleaned"
        return 1
    fi
    if [ -f "${CINDER_USER_INPUT_STORAGE_CONF_DIRECTORY}/ext_storage_${name}.conf" ] ; then
        echo "storage ${name} still exists, delete it with delete_storage"
        return 1
    fi
    if ! is_control_node ; then
        echo "run this on a control node"
        return 1
    fi
    source $HEX_TUN $SETTINGS_TXT manila.enabled
    if [ "x$T_manila_enabled" == "xfalse" ] ; then
        echo "Manila is disabled"
        return 0
    fi

    local rows=""
    if ! rows="$(_cinder_storage_manila_rows "$name")" ; then
        echo "Manila shares or share servers of storage ${name} could not be read"
        return 1
    fi

    local kind="" id="" host="" net="" to="" nets="" servers=""
    local shares_deleted="" shares_left="" servers_deleted="" servers_left=""

    # shares first: a share server is in use while it has shares
    while read -r -u 3 kind id host net ; do
        [ "$kind" == "share" ] || continue
        if [[ "$host" == *"@${name}#"* ]] ; then
            if ! _cinder_manila_set_host share "$id" "$host" "${host%%@*}@generic#${host#*#}" ; then
                echo "share ${id} at ${host} could not be moved to generic"
                return 1
            fi
        elif [ "$host" != "-" ] && { [[ "$host" != *"@generic#"* ]] || [ "${host#*#}" == "GENERIC" ]; } ; then
            echo "share ${id} is at ${host}, not on storage ${name}"
            return 1
        fi
        $OPENSTACK share delete --force --wait "$id" >/dev/null 2>&1 </dev/null
        shares_deleted+="${shares_deleted:+ }${id}"
    done 3<<< "$rows"

    if ! rows="$(_cinder_storage_manila_rows "$name")" ; then
        echo "Manila shares or share servers of storage ${name} could not be read"
        return 1
    fi
    shares_left="$(awk '$1 == "share" {print $2}' <<< "$rows" | xargs)"
    if [ -n "$shares_left" ] ; then
        echo "storage ${name}: shares not deleted: ${shares_left}"
        return 1
    fi
    [ -z "$shares_deleted" ] || echo "storage ${name}: shares deleted: ${shares_deleted}"

    # a server whose delete fails goes back to <name>, so the next run finds it
    while read -r -u 3 kind id host net ; do
        [ "$kind" == "server" ] || continue
        to="${host%@*}@generic"
        if ! _cinder_manila_set_host server "$id" "$host" "$to" ; then
            echo "share server ${id} at ${host} could not be moved to generic"
            return 1
        fi
        $OPENSTACK share server delete --wait "$id" >/dev/null 2>&1 </dev/null
        servers="$($OPENSTACK share server list -f json 2>/dev/null </dev/null)"
        if json_is_array "$servers" && ! jq -e --arg i "$id" 'any(.[]; .ID == $i)' <<< "$servers" >/dev/null ; then
            servers_deleted+="${servers_deleted:+ }${id}"
        else
            _cinder_manila_set_host server "$id" "$to" "$host"
            servers_left+="${servers_left:+ }${id}"
        fi
        [ "$net" == "-" ] || [[ " $nets " == *" $net "* ]] || nets+="${nets:+ }${net}"
    done 3<<< "$rows"
    [ -z "$servers_deleted" ] || echo "storage ${name}: share servers deleted: ${servers_deleted}"
    [ -z "$nets" ] || echo "share networks its share servers used, delete them if nothing else uses them: ${nets}"
    if [ -n "$servers_left" ] ; then
        echo "storage ${name}: share servers not deleted: ${servers_left}"
        return 1
    fi

    if $OPENSTACK share type show "$name" >/dev/null 2>&1 </dev/null ; then
        if ! $OPENSTACK share type delete "$name" >/dev/null 2>&1 </dev/null ; then
            echo "storage ${name}: share type ${name} not deleted"
            return 1
        fi
        echo "storage ${name}: share type ${name} deleted"
    fi

    echo "storage ${name}: nothing left on Manila"
    return 0
}

cinder_apply_default_storage()
{
    local exec_output=""
    local exec_error=""

    local storage_name="${1:-""}"

    if [ -z "$storage_name" ] ; then
        return 0
    fi

    # edit the policy file
    local input_dir="$(MakeTempDir)"
    mkdir -p "${input_dir}/external_storage"
    cp -f "/etc/policies/external_storage/external_storage1_0.yml" "${input_dir}/external_storage/"
    local ext_storage_policy_file="${input_dir}/external_storage/external_storage1_0.yml"

    # default volume type
    if ! _hex_function exec_output exec_error \
        yq -i \
        ".volumeType.default = \"${storage_name}\"" \
        "$ext_storage_policy_file" ; then
        return 1
    fi

    # apply configs, and restart services
    if ! $HEX_CFG apply "$input_dir" ; then
        return 1
    fi

    return 0
}

cinder_set_default_storage()
{
    # input format: {
    #   name: "",
    # }
    #
    # stdout format: {
    #   message: "",
    # }
    #
    # stderr format: {
    #   message: "",
    # }

    # process inputs
    local input="${1:-""}"
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local name="$(json_get_value "$input" ".name")"
    if [ -z "$name" ] ; then
        # The field name is required.
        jq -c -n \
            '{message: "field name should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # check if the storage is a valid backend
    if [[ "$name" != "CubeStorage" ]] ; then
        local backend_ini="$(filesystem_read_file "$SETTINGS_TXT" \
            | grep "cinder\.storage\.backend\..*\.name")"
        local backend_config="$(ini_unmarshal_config "$backend_ini")"

        if ! _hex_function_ret jq -e \
            ".[].attributes[] | select(.value == \"${name}\") | length > 0" \
            <(printf "%s" "$backend_config") ; then
            jq -c -n \
                --arg message "storage ${name} does not exist" \
                '{message: $message}' \
                >&2
            return 1
        fi
    fi

    # apply changes
    if ! cinder_apply_default_storage "$name" ; then
        jq -c -n \
            --arg message "failed to set the default storage to ${name}" \
            '{message: $message}' \
            >&2
        return 2
    fi

    jq -c -n \
        --arg message "the default storage is set to ${name}" \
        '{message: $message}'
}

cinder_get_default_storage()
{
    # stdout format: {
    #   name: "",
    # }

    local volume_type_default="$(ini_read_value \
        "$SETTINGS_TXT" \
        "" \
        "cinder.storage.volumeType.default")"

    jq -c -n \
        --arg name "$volume_type_default" \
        '{name: $name}'
}

cinder_test_storage()
{
    # input format: {
    #   name: "",
    # }
    #
    # stdout format: {
    #   isCinderServiceUp: true,
    #   isTestVolumeSuccessful: true,
    # }

    local exec_output=""
    local exec_error=""
    local output_template='{
isCinderServiceUp: $isCinderServiceUp | test("true"),
isTestVolumeSuccessful: $isTestVolumeSuccessful | test("true")
}'

    # process inputs
    local input="${1:-""}"
    if ! is_valid_json "$input" ; then
        # The input is not a valid JSON string.
        jq -c -n \
            '{message: "the input is not a valid JSON string"}' \
            >&2
        return "$ERROR_JSON_INVALID_JSON"
    fi

    local name="$(json_get_value "$input" ".name")"
    if [ -z "$name" ] ; then
        # The field name is required.
        jq -c -n \
            '{message: "field name should not be blank"}' \
            >&2
        return "$ERROR_JSON_KEY_MISSING"
    fi

    # test volume service status
    _hex_function exec_output exec_error $OPENSTACK volume service list -f json
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    _hex_function \
        exec_output \
        exec_error \
        jq -r \
        ".[] | select(.Binary == \"cinder-volume\" and .Host == \"${name}@${name}\") | .Status == \"enabled\" and .State == \"up\"" \
        <(printf "%s" "$exec_output")
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    if ! cinder_is_all_true "$exec_output" ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi

    # test volume backend pool status
    _hex_function exec_output exec_error $OPENSTACK volume backend pool list -f json
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    _hex_function \
        exec_output \
        exec_error \
        jq -r \
        ".[] | select(.Name == \"${name}@${name}#${name}\") | length > 0" \
        <(printf "%s" "$exec_output")
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    if ! cinder_is_all_true "$exec_output" ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi

    # test volume type status
    _hex_function exec_output exec_error $OPENSTACK volume type list -f json
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    _hex_function \
        exec_output \
        exec_error \
        jq -e \
        "any(.[]; .Name == \"${name}\")" \
        <(printf "%s" "$exec_output")
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    if ! cinder_is_all_true "$exec_output" ; then
        jq -c -n \
            --arg isCinderServiceUp "false" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi

    # test volume creation
    local test_volume_name="test-volume-$(echo $RANDOM)"
    _hex_function \
        exec_output \
        exec_error \
        $OPENSTACK volume create \
        --size 1 \
        --type "$name" \
        --description "volume for testing storage ${name}" \
        "$test_volume_name" \
        -c id -f value
    if [[ "$?" != "0" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "true" \
            --arg isTestVolumeSuccessful "false" \
            "$output_template" \
            >&2
        return 1
    fi
    local volume_id="$exec_output"

    local success="false"
    local i="0"
    for i in {1..60} ; do
        _hex_function \
            exec_output \
            exec_error \
            $OPENSTACK volume show "$volume_id" -f json
        if [[ "$?" != "0" ]] ; then
            continue
        fi

        _hex_function exec_output exec_error \
            jq -r ".status == \"available\"" <(printf "%s" "$exec_output")
        if [[ "$?" != "0" ]] ; then
            continue
        fi

        if cinder_is_all_true "$exec_output" ; then
            success="true"
            break
        fi
        sleep 1
    done

    _hex_function_ret $OPENSTACK volume delete --force "$volume_id"

    if [[ "$success" != "true" ]] ; then
        jq -c -n \
            --arg isCinderServiceUp "true" \
            --arg isTestVolumeSuccessful "$success" \
            "$output_template" \
            >&2
        return 1
    fi

    jq -c -n \
        --arg isCinderServiceUp "true" \
        --arg isTestVolumeSuccessful "$success" \
        "$output_template"
    return 0
}

# cinder_move_preflight refusal/warning strings
readonly ERROR_CINDER_MOVE_SAME_TYPE="destination tier is the volume's current tier"
readonly ERROR_CINDER_MOVE_NO_SUCH_TYPE="destination tier does not exist"
readonly ERROR_CINDER_MOVE_VM_NOT_RUNNING="the attached instance must be running or paused"
readonly ERROR_CINDER_MOVE_MULTIATTACH="volume has more than one read/write attachment"
readonly ERROR_CINDER_MOVE_MULTIATTACH_MISMATCH="the two tiers differ in multiattach capability, which an attached volume cannot cross"
readonly ERROR_CINDER_MOVE_ENCRYPTED="an attached encrypted volume cannot be moved"
readonly ERROR_CINDER_MOVE_HAS_SNAPSHOTS="volume must not have snapshots"
readonly ERROR_CINDER_MOVE_REPLICATED="volume must not be replicated"
readonly ERROR_CINDER_MOVE_IN_GROUP="volume must not belong to a group"
readonly ERROR_CINDER_MOVE_QOS_FRONTEND="front-end QoS differs between the tiers"
readonly WARN_CINDER_MOVE_SAME_CLUSTER_SAME_POOL="destination resolves to the same ceph cluster and pool, so the copy is pointless work"
readonly WARN_CINDER_MOVE_BACKEND_UNRESOLVED="the ceph cluster and pool behind one of the tiers cannot be determined"
readonly ERROR_CINDER_MOVE_DOMAIN_MISSING="the instance has no libvirt domain on its recorded host"
readonly ERROR_CINDER_MOVE_DOMAIN_NOT_LIVE="the instance's domain is not running or paused"
readonly ERROR_CINDER_MOVE_DISK_NOT_IN_DOMAIN="the attached disk is not present in the instance's domain"
readonly ERROR_CINDER_MOVE_DISPATCH_FAILED="retype command failed"
readonly ERROR_CINDER_MOVE_BACKEND_DOWN="the destination tier's cinder-volume service is not up"

# record a blocker; all are reported, not just the first
_pf_block() { _pf_codes+=("$1"); _pf_reasons+=("$2"); }

# record a warning; never makes ok false
_pf_warn()  { _pf_wcodes+=("$1"); _pf_wreasons+=("$2"); }

# print verdict JSON: first blocker as code/reason, plus all blockers/warnings
_cinder_preflight_json()
{
    local i first_code="OK" first_reason="ok" blockers="" warnings="" ok=true
    if [ ${#_pf_codes[@]} -gt 0 ] ; then
        ok=false
        first_code="${_pf_codes[0]}"
        first_reason="${_pf_reasons[0]}"
        for i in "${!_pf_codes[@]}" ; do
            [ -n "$blockers" ] && blockers="${blockers},"
            blockers="${blockers}{\"code\":\"${_pf_codes[$i]}\",\"reason\":\"${_pf_reasons[$i]}\"}"
        done
    fi
    for i in "${!_pf_wcodes[@]}" ; do
        [ -n "$warnings" ] && warnings="${warnings},"
        warnings="${warnings}{\"code\":\"${_pf_wcodes[$i]}\",\"reason\":\"${_pf_wreasons[$i]}\"}"
    done
    printf '{"ok":%s,"code":"%s","reason":"%s","blockers":[%s],"warnings":[%s],"src_type":"%s","dst_type":"%s","size_gb":%s,"attached_to":"%s"}\n' \
        "$ok" "$first_code" "$first_reason" "$blockers" "$warnings" \
        "$_pf_src_type" "$_pf_dst_type" "${_pf_size:-0}" "${_pf_attached:-}"
}

_pf_volume()      { $OPENSTACK volume show "$1" -f json 2>/dev/null; }
# --all-projects: admin otherwise lists only its own project's snapshots, so a tenant volume looks clean
_pf_snapshots()   { $OPENSTACK volume snapshot list --all-projects --volume "$1" -f value -c ID 2>/dev/null; }
# one whole name: hex_cli passes a destination typed on its command line as is,
# and grep would read a pattern, or one pattern per line of it
_pf_type_exists()
{
    local t
    while IFS= read -r t ; do
        [ "$t" == "$1" ] && return 0
    done < <($OPENSTACK volume type list -f value -c Name 2>/dev/null)
    return 1
}
_pf_vm_state()    { $OPENSTACK server show "$1" -f value -c status 2>/dev/null; }

# a cinder-volume service of backend section $1 is enabled and up
_pf_backend_up()
{
    [ "$($OPENSTACK volume service list --service cinder-volume -f json 2>/dev/null \
        | jq -r --arg s "$1" \
            'any(.[]; (.Host | endswith("@" + $s)) and .Status == "enabled" and .State == "up")' \
            2>/dev/null)" == "true" ]
}

# cinder.conf section of volume type $1, from its volume_backend_name
_pf_type_backend_section()
{
    local t="$1" b
    b=$($OPENSTACK volume type show "$t" -f json 2>/dev/null | jq -r '.properties.volume_backend_name // ""')
    b=$(echo "$b" | tr -d '[:space:]')
    case "$b" in
        ""|null)
            # the built-in type predates the extra spec on some upgrades
            [ "$t" == "CubeStorage" ] || return 1
            echo ceph ;;
        *)  echo "$b" ;;
    esac
}

# read key $3 from section $2 of ini file $1
_pf_ini_get()
{
    [ -r "$1" ] || return 1
    awk -F= -v s="[$2]" -v k="$3" '
        $0 == s { inside = 1; next }
        /^[[:space:]]*\[/ { inside = 0 }
        inside {
            key = $1; gsub(/[[:space:]]/, "", key)
            if (key == k) {
                sub(/^[^=]*=[[:space:]]*/, "", $0)
                gsub(/[[:space:]]+$/, "", $0)
                print; exit
            }
        }' "$1" 2>/dev/null
}

# "<fsid>:<pool>" of backend section $1; non-zero if unresolved
_pf_backend_fsid_pool()
{
    local sec="$1" conf pool
    conf=$(_pf_ini_get /etc/cinder/cinder.conf "$sec" rbd_ceph_conf)
    [ -n "$conf" ] || conf=$(_pf_ini_get "/etc/cinder/cinder.d/ext_storage_${sec}.conf" "$sec" rbd_ceph_conf)
    [ -n "$conf" ] || conf=/etc/ceph/ceph.conf
    pool=$(_pf_ini_get /etc/cinder/cinder.conf "$sec" rbd_pool)
    [ -n "$pool" ] || pool=$(_pf_ini_get "/etc/cinder/cinder.d/ext_storage_${sec}.conf" "$sec" rbd_pool)
    [ -n "$pool" ] || return 1
    local fsid
    fsid=$(timeout 20 ceph -c "$conf" fsid 2>/dev/null)
    # a cluster that answers nothing must not resolve to ":pool"
    [ -n "$fsid" ] || return 1
    echo "${fsid}:${pool}"
}

# backend section $1 has a known volume_driver that is not rbd (NFS, Dell, ...)
_pf_backend_non_rbd()
{
    local sec="$1" drv
    drv=$(_pf_ini_get /etc/cinder/cinder.conf "$sec" volume_driver)
    [ -n "$drv" ] || drv=$(_pf_ini_get "/etc/cinder/cinder.d/ext_storage_${sec}.conf" "$sec" volume_driver)
    [ -n "$drv" ] && [ "${drv##*.}" != "RBDDriver" ]
}

_pf_type_multiattach() { [ "$($OPENSTACK volume type show "$1" -f json 2>/dev/null | jq -r '.properties.multiattach // ""')" == "<is> True" ]; }
_pf_type_encrypted()   { [ -n "$($OPENSTACK volume type show "$1" -f value -c encryption 2>/dev/null | tr -d '[:space:]')" ]; }

# attached device path of volume $1 (e.g. /dev/sdb)
_pf_attached_device() { $OPENSTACK volume show "$1" -f json 2>/dev/null | jq -r '.attachments[0].device // ""'; }

# "<domstate>|<disk targets>" of instance $1; non-zero if the probe could not run
_pf_domain_probe()
{
    local inst="$1" host dom out
    host=$($OPENSTACK server show "$inst" -f value -c OS-EXT-SRV-ATTR:host 2>/dev/null)
    dom=$($OPENSTACK server show "$inst" -f value -c OS-EXT-SRV-ATTR:instance_name 2>/dev/null)
    [ -n "$host" ] && [ -n "$dom" ] || return 1
    out=$(timeout 30 cubectl node exec -o "$host" -pn \
        "virsh domstate $dom 2>/dev/null | head -1; virsh domblklist $dom 2>/dev/null | awk 'NR>2{print \$1}'" \
        2>/dev/null) || return 1
    printf '%s|%s\n' \
        "$(echo "$out" | head -1 | tr -d '\r')" \
        "$(echo "$out" | tail -n +2 | tr '\n' ' ' | sed 's/ *$//')"
}

# Compare QoS front-end settings between two volume types.
# Return 0 (true) if they differ, 1 (false) if they match or cannot be compared.
_pf_qos_differs()
{
    local src="$1" dst="$2"
    local src_qos_id dst_qos_id
    local src_consumer dst_consumer
    local src_frontend dst_frontend

    src_qos_id=$($OPENSTACK volume type show "$src" -f json 2>/dev/null | jq -r '.qos_specs_id // ""')
    dst_qos_id=$($OPENSTACK volume type show "$dst" -f json 2>/dev/null | jq -r '.qos_specs_id // ""')

    # If either has no QoS, they don't differ (return 1)
    if [ -z "$src_qos_id" ] || [ -z "$dst_qos_id" ] ; then
        return 1
    fi

    # If same spec ID, they don't differ (return 1)
    if [ "$src_qos_id" == "$dst_qos_id" ] ; then
        return 1
    fi

    # Get the consumer field for each spec. It is "volume qos show": osc has no
    # "qos specs" command, and a lookup that fails here reads as consumer "", i.e. as
    # front-end, which blocks moves between two back-end-only specs.
    src_consumer=$($OPENSTACK volume qos show "$src_qos_id" -f json 2>/dev/null | jq -r '.consumer // ""')
    dst_consumer=$($OPENSTACK volume qos show "$dst_qos_id" -f json 2>/dev/null | jq -r '.consumer // ""')

    # Extract front-end-relevant QoS: "" if back-end only, spec ID if front-end or both
    if [ "$src_consumer" = "back-end" ] ; then
        src_frontend=""
    else
        src_frontend="$src_qos_id"
    fi

    if [ "$dst_consumer" = "back-end" ] ; then
        dst_frontend=""
    else
        dst_frontend="$dst_qos_id"
    fi

    # Compare: return 0 if different, 1 if same
    [ "$src_frontend" != "$dst_frontend" ]
}

# Can $1 move to tier $2? Prints JSON; 0 = may proceed.
cinder_move_preflight()
{
    local vol_id="$1" _pf_dst_type="$2" v
    local _pf_src_type="" _pf_size=0 _pf_attached=""
    local _pf_codes=() _pf_reasons=()
    local _pf_wcodes=() _pf_wreasons=()

    v=$(_pf_volume "$vol_id")
    # the client reports the tier as .type; .volume_type is a fallback for older output
    _pf_src_type=$(echo "$v" | jq -r '.type // .volume_type // ""')
    _pf_size=$(echo "$v" | jq -r '.size // 0')
    _pf_attached=$(echo "$v" | jq -r '.attachments[0].server_id // ""')

    # no valid distinct destination: stop here
    if [ "$_pf_src_type" == "$_pf_dst_type" ] ; then
        _pf_block E_SAME_TYPE "$ERROR_CINDER_MOVE_SAME_TYPE"
        _cinder_preflight_json; return 1
    fi
    if ! _pf_type_exists "$_pf_dst_type" ; then
        _pf_block E_NO_SUCH_TYPE "$ERROR_CINDER_MOVE_NO_SUCH_TYPE"
        _cinder_preflight_json; return 1
    fi

    # From here every check accumulates.
    if [ -n "$(_pf_snapshots "$vol_id")" ] ; then
        _pf_block E_HAS_SNAPSHOTS "$ERROR_CINDER_MOVE_HAS_SNAPSHOTS"
    fi
    local rep=$(echo "$v" | jq -r '.replication_status // "None"')
    if [ "$rep" != "None" ] && [ "$rep" != "disabled" ] && [ "$rep" != "not-capable" ] ; then
        _pf_block E_REPLICATED "$ERROR_CINDER_MOVE_REPLICATED"
    fi
    if [ "$(echo "$v" | jq -r '.group_id // "null"')" != "null" ] ; then
        _pf_block E_IN_GROUP "$ERROR_CINDER_MOVE_IN_GROUP"
    fi
    if [ "$(echo "$v" | jq -r '.attachments | length')" -gt 1 ] ; then
        _pf_block E_MULTIATTACH "$ERROR_CINDER_MOVE_MULTIATTACH"
    fi
    # attached volumes cannot cross a multiattach or encryption difference
    if [ -n "$_pf_attached" ] ; then
        local src_ma=no dst_ma=no
        _pf_type_multiattach "$_pf_src_type" && src_ma=yes
        _pf_type_multiattach "$_pf_dst_type" && dst_ma=yes
        if [ "$src_ma" != "$dst_ma" ] ; then
            _pf_block E_MULTIATTACH_MISMATCH "$ERROR_CINDER_MOVE_MULTIATTACH_MISMATCH"
        fi
        if _pf_type_encrypted "$_pf_src_type" || _pf_type_encrypted "$_pf_dst_type" ; then
            _pf_block E_ENCRYPTED "$ERROR_CINDER_MOVE_ENCRYPTED"
        fi
    fi
    local nova_state_bad=no
    if [ -n "$_pf_attached" ] ; then
        case "$(_pf_vm_state "$_pf_attached")" in
            ACTIVE|PAUSED|RESIZED) ;;
            *) _pf_block E_VM_NOT_RUNNING "$ERROR_CINDER_MOVE_VM_NOT_RUNNING"; nova_state_bad=yes ;;
        esac
    fi
    if _pf_qos_differs "$_pf_src_type" "$_pf_dst_type" ; then
        _pf_block E_QOS_FRONTEND_DIFFERS "$ERROR_CINDER_MOVE_QOS_FRONTEND"
    fi
    # warn (not block) on same fsid+pool or an unresolved backend
    local src_sec dst_sec src_fp dst_fp
    src_sec=$(_pf_type_backend_section "$_pf_src_type") || src_sec=""
    dst_sec=$(_pf_type_backend_section "$_pf_dst_type") || dst_sec=""
    # only two rbd backends can share a ceph cluster and pool; a non-rbd side has none to resolve
    if ! _pf_backend_non_rbd "$src_sec" && ! _pf_backend_non_rbd "$dst_sec" ; then
        src_fp=$(_pf_backend_fsid_pool "$src_sec") || src_fp=""
        dst_fp=$(_pf_backend_fsid_pool "$dst_sec") || dst_fp=""
        if [ -z "$src_fp" ] || [ -z "$dst_fp" ] ; then
            _pf_warn W_BACKEND_UNRESOLVED "$WARN_CINDER_MOVE_BACKEND_UNRESOLVED"
        elif [ "$src_fp" == "$dst_fp" ] ; then
            _pf_warn W_SAME_CLUSTER_SAME_POOL "$WARN_CINDER_MOVE_SAME_CLUSTER_SAME_POOL"
        fi
    fi
    # the scheduler would fail the retype later with NoValidBackend
    if [ -n "$dst_sec" ] && ! _pf_backend_up "$dst_sec" ; then
        _pf_block E_BACKEND_DOWN "$ERROR_CINDER_MOVE_BACKEND_DOWN"
    fi

    # check the live libvirt domain; skip if the probe cannot run
    if [ -n "$_pf_attached" ] ; then
        local probe dom_state dom_disks dev
        if probe=$(_pf_domain_probe "$_pf_attached") ; then
            dom_state=${probe%%|*}
            dom_disks=${probe#*|}
            if [ -z "$dom_state" ] ; then
                _pf_block E_DOMAIN_MISSING "$ERROR_CINDER_MOVE_DOMAIN_MISSING"
            else
                case "$dom_state" in
                    running|paused) ;;
                    # the same fact nova already reported; report it once
                    *) [ "$nova_state_bad" == "no" ] && \
                       _pf_block E_DOMAIN_NOT_LIVE "$ERROR_CINDER_MOVE_DOMAIN_NOT_LIVE" ;;
                esac
                dev=$(basename "$(_pf_attached_device "$vol_id")")
                if [ -n "$dev" ] && ! echo " $dom_disks " | grep -q " $dev " ; then
                    _pf_block E_DISK_NOT_IN_DOMAIN "$ERROR_CINDER_MOVE_DISK_NOT_IN_DOMAIN"
                fi
            fi
        else
            log_info "move preflight: domain probe unavailable for $_pf_attached, proceeding"
        fi
    fi

    _cinder_preflight_json
    [ ${#_pf_codes[@]} -eq 0 ]
}
_civ_name_id() { ${CINDER:-/usr/bin/cinder} show "$1" 2>/dev/null | awk -F'|' '/os-vol-mig-status-attr:name_id/{print $3}' | tr -d ' '; }

# RBD image name of volume $1 (uses name_id after a migration)
cinder_volume_image_name()
{
    local nid=$(_civ_name_id "$1")
    case "$nid" in ""|None|null) echo "volume-$1" ;; *) echo "volume-$nid" ;; esac
}

# Wait up to $3 seconds (default 60) for the retype of volume $1 to type $2 to
# settle. Prints {state: done|in_progress|failed|unknown, ...}; 1 if failed.
cinder_move_outcome()
{
    local vol_id="$1" dst_type="$2" timeout="${3:-60}"
    local deadline=$((SECONDS + timeout)) v="" status=""

    while : ; do
        v="$($OPENSTACK volume show "$vol_id" -f json 2>/dev/null)"
        status="$(echo "$v" | jq -r '.status // ""' 2>/dev/null)"
        if { [ -n "$status" ] && [ "$status" != "retyping" ] ; } || [ $SECONDS -ge $deadline ] ; then
            break
        fi
        sleep 3
    done

    local type="$(echo "$v" | jq -r '.type // .volume_type // ""' 2>/dev/null)"
    local host="$(echo "$v" | jq -r '."os-vol-host-attr:host" // ""' 2>/dev/null)"
    local mig="$(echo "$v" | jq -r '.migration_status // ""' 2>/dev/null)"
    local state=""
    if [ -z "$status" ] ; then
        state=unknown
    elif [ "$status" == "retyping" ] ; then
        state=in_progress
    elif [ "$type" == "$dst_type" ] ; then
        state=done
    else
        state=failed
    fi

    jq -c -n --arg state "$state" --arg status "$status" --arg type "$type" \
        --arg host "$host" --arg mig "$mig" \
        '{state: $state, status: $status, type: $type, host: $host, migration_status: $mig}'
    [ "$state" != "failed" ]
}

# preflight, then retype volume $1 to type $2; prints result JSON
cinder_move_volume()
{
    local vol_id="$1" dst_type="$2"
    local pf_output

    pf_output=$(cinder_move_preflight "$vol_id" "$dst_type")

    if [ $? -ne 0 ] ; then
        echo "$pf_output"
        return 1
    fi

    if ! ${CINDER:-/usr/bin/cinder} retype --migration-policy on-demand "$vol_id" "$dst_type" >/dev/null 2>&1 ; then
        jq -c -n \
            --arg code "E_DISPATCH_FAILED" \
            --arg reason "$ERROR_CINDER_MOVE_DISPATCH_FAILED" \
            '{ok:false,"code":$code,"reason":$reason}'
        return 1
    fi

    jq -c -n '{ok:true,"code":"OK","reason":"ok","dispatched":true}'
    return 0
}
