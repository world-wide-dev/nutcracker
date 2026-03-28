#!/usr/bin/env bash

VERSION="1.0.0"

DEV_MODE=0
FAKE_UPS_FILE="/tmp/nutcracker_ups"

### CONFIG ###

STATE_FILE="/run/nut/nutcracker.state"
CONFIG_FILE="/etc/nut/nutcracker.conf"

GRACE_DELAY=60
GRACE_RUNTIME=420
FORCE_RUNTIME=240
HOST_RUNTIME=120

LOOP_DELAY=2

GRACE_DEP_FORCE_DELAY=5
GRACE_NON_DEP_START=8
NON_DEP_INTERVAL=5

UPS_WARN_FAIL=6        # already have
UPS_CRIT_FAIL=30       # ~60 seconds

### GLOBAL STATE ###

STAGE=0
OUTAGE_START=0
FORCE_DONE=0

UPS_STATUS=""
UPS_RUNTIME=0

UPS_FAIL_COUNT=0

LOOP_COUNT=0

GRACEFUL_START_LOOP=0
NON_DEP_INDEX=0
CURRENT_VM=""

RUNNING_VMS=""


### LOGGING ###

log() {
    msg="$1"
    logger -t nutcracker "$msg"
    echo "$(date '+%F %T') $msg" >> /var/log/nutcracker.log
}


### STATE IO ###

load_state() {

    if [[ -f $STATE_FILE ]]; then
        source "$STATE_FILE" 2>/dev/null || true
    fi

}


init_state_defaults() {

    STAGE=${STAGE:-0}
    OUTAGE_START=${OUTAGE_START:-0}
    FORCE_DONE=${FORCE_DONE:-0}
    RUNNING_VMS=${RUNNING_VMS:-""}
    LOOP_COUNT=${LOOP_COUNT:-0}
    GRACEFUL_START_LOOP=${GRACEFUL_START_LOOP:-0}
    NON_DEP_INDEX=${NON_DEP_INDEX:-0}
    CURRENT_VM=${CURRENT_VM:-""}
    DEP_VMS=${DEP_VMS:-""}
    NON_DEP_VMS=${NON_DEP_VMS:-""}

}


save_state() {

    tmp=$(mktemp)

    cat > "$tmp" <<EOF
STAGE=$STAGE
OUTAGE_START=$OUTAGE_START
FORCE_DONE=$FORCE_DONE
RUNNING_VMS="$RUNNING_VMS"
GRACEFUL_START_LOOP=$GRACEFUL_START_LOOP
NON_DEP_INDEX=$NON_DEP_INDEX
CURRENT_VM="$CURRENT_VM"
EOF

    mv "$tmp" "$STATE_FILE"

}

snapshot_running_vms() {

    RUNNING_VMS=$(qm list | awk 'NR>1 && $3=="running" {print $1}' | tr '\n' ' ')

    if [[ -z $RUNNING_VMS ]]; then
        log "No running VMs detected"
    else
        log "Snapshot running VMs: $RUNNING_VMS"
    fi

}


### UPS READ ###

read_ups() {

    if (( DEV_MODE == 1 )) && [[ -f $FAKE_UPS_FILE ]]; then
        UPS_DATA=$(cat "$FAKE_UPS_FILE")
    else
        UPS_DATA=$(upsc ups@localhost 2>/dev/null)
    fi

    #UPS_DATA=$(upsc ups@localhost 2>/dev/null)

    UPS_STATUS=$(grep "^ups.status:" <<< "$UPS_DATA" | cut -d' ' -f2-)
    UPS_RUNTIME=$(grep "^battery.runtime:" <<< "$UPS_DATA" | awk '{print $2}')

    if [[ -z $UPS_STATUS ]]; then
        log "UPS read failed"
        UPS_STATUS="UNKNOWN"
        return
    fi

    UPS_RUNTIME=${UPS_RUNTIME:-0}

}


### HELPERS ###

now() {
    date +%s
}


elapsed() {
    echo $(( $(now) - ${OUTAGE_START:-0} ))
}


grace_elapsed() {

    echo $((LOOP_COUNT - GRACEFUL_START_LOOP))

}


set_stage() {

    NEW_STAGE="$1"

    if [[ $NEW_STAGE -lt $STAGE ]]; then
        return
    fi

    if [[ "$STAGE" != "$NEW_STAGE" ]]; then

        OLD_STAGE="$STAGE"

        STAGE="$NEW_STAGE"

        log "Stage change $OLD_STAGE → $STAGE"

        stage_enter "$STAGE"

        save_state
    fi
}


reset_state() {

    log "Power restored, resetting state"

    OLD_STAGE=$STAGE

    STAGE=0
    OUTAGE_START=0
    FORCE_DONE=0
    GRACEFUL_START_LOOP=0
    NON_DEP_INDEX=0
    CURRENT_VM=""

    if [[ $OLD_STAGE -ne 0 ]]; then
        save_state
    fi

}


is_vm_running() {

    qm status "$1" | grep -q running

}


shutdown_vm() {

    local vm="$1"

    log "Graceful shutdown VM $vm"

    qm shutdown "$vm" >/dev/null 2>&1 &

}


force_vm() {

    local vm="$1"

    log "Force stopping VM $vm"

    qm stop "$vm" --skiplock >/dev/null 2>&1 &

}


### STATE MACHINE ###


handle_normal() {

    if [[ $UPS_STATUS == *OB* ]] || [[ $UPS_STATUS == *LB* ]]; then

        log "Outage detected"

        OUTAGE_START=$(now)

        set_stage 1
    fi

}



handle_outage_timer() {

    if [[ $UPS_STATUS == *OL* ]] && [[ $STAGE -ne 0 ]]; then
        reset_state
        return
    fi

    if [[ $UPS_RUNTIME -lt $HOST_RUNTIME ]]; then
        set_stage 4
        return
    fi

    if [[ $UPS_RUNTIME -lt $FORCE_RUNTIME ]]; then
        set_stage 3
        return
    fi

    if [[ $UPS_STATUS == *LB* ]]; then
        set_stage 3
        return
    fi

    if [[ $(elapsed) -gt $GRACE_DELAY ]]; then
        set_stage 2
        return
    fi

    if [[ $UPS_RUNTIME -lt $GRACE_RUNTIME ]]; then
        set_stage 2
    fi

}



handle_graceful() {

    graceful_progress

    if [[ $UPS_STATUS == *OL* ]] && [[ $STAGE -ne 0 ]]; then
        reset_state
        return
    fi

    if [[ $UPS_RUNTIME -lt $HOST_RUNTIME ]]; then
        set_stage 4
        return
    fi

    if [[ $UPS_RUNTIME -lt $FORCE_RUNTIME ]]; then
        set_stage 3
        return
    fi

    if [[ $UPS_STATUS == *LB* ]]; then
        set_stage 3
    fi

}



handle_force() {

    force_progress

    if [[ $UPS_STATUS == *OL* ]] && [[ $STAGE -ne 0 ]]; then
        reset_state
        return
    fi

    if [[ $UPS_RUNTIME -lt $HOST_RUNTIME ]]; then
        set_stage 4
    fi

}



handle_host() {

    if [[ $STAGE -ne 4 ]]; then
        return
    fi

    log "HOST shutdown stage reached"

    snapshot_running_vms

    if [[ -z $RUNNING_VMS ]]; then
        log "No VMs remaining"
    else

        log "Final force stop of remaining VMs"

        for vm in $RUNNING_VMS; do
            force_vm "$vm"
        done

        sleep 1

    fi

    STAGE=5
    save_state

    sleep 2

    log "Shutting down host"

    sync
    sleep 2

    shutdown -h now

    exit 0
}


graceful_progress() {

    if (( GRACEFUL_START_LOOP == 0 )); then
        return
    fi

    local elapsed
    elapsed=$(grace_elapsed)

    # DEP shutdown
    if (( elapsed == 1 )); then
        for vm in $DEP_VMS; do

            if [[ $RUNNING_VMS == *"$vm"* ]]; then
                shutdown_vm "$vm"
            fi

        done
    fi

    # DEP force
    if (( elapsed == GRACE_DEP_FORCE_DELAY + 1 )); then
        for vm in $DEP_VMS; do
            if [[ $RUNNING_VMS == *"$vm"* ]] && is_vm_running "$vm"; then
                force_vm "$vm"
            fi
        done
    fi

    # NON_DEP queue
    if (( elapsed < GRACE_NON_DEP_START )); then
        return
    fi

    if (( elapsed % NON_DEP_INTERVAL != 0 )); then
        return
    fi

    # verify previous VM
    if [[ -n $CURRENT_VM ]]; then

        if is_vm_running "$CURRENT_VM"; then

            log "Previous VM still running, forcing $CURRENT_VM"

            force_vm "$CURRENT_VM"

            return
        fi

    fi

    CURRENT_VM=""

    # next NON_DEP VM
    VMID=$(echo $NON_DEP_VMS | awk "{print \$$((NON_DEP_INDEX+1))}")

    if [[ -z $VMID ]]; then
        return
    fi

    if [[ $RUNNING_VMS != *"$VMID"* ]]; then
        ((NON_DEP_INDEX++))
        save_state
        return
    fi

    log "Graceful shutdown NON_DEP VM $VMID"

    shutdown_vm "$VMID"

    CURRENT_VM="$VMID"

    ((NON_DEP_INDEX++))

    save_state

}


force_progress() {

    if (( FORCE_DONE == 2 )); then
        return
    fi

    snapshot_running_vms

    if [[ -z $RUNNING_VMS ]]; then
        log "No running VMs detected"
        FORCE_DONE=2
        save_state
        return
    fi

    # Phase 1: DEP only
    if (( FORCE_DONE == 0 )); then

        log "Force stopping DEP VMs"

        for vm in $DEP_VMS; do
            if is_vm_running "$vm"; then
                force_vm "$vm"
            fi
        done

        FORCE_DONE=1
        save_state
        return
    fi

    # Phase 2: everything else (run ONCE)
    if (( FORCE_DONE == 1 )); then

        log "Force stopping ALL remaining VMs"

        for vm in $RUNNING_VMS; do
            if is_vm_running "$vm"; then
                force_vm "$vm"
            fi
        done

        FORCE_DONE=2
        save_state
        return
    fi

}


stage_enter() {

    case "$1" in

        2)

            log "Entering graceful shutdown stage"

            GRACEFUL_START_LOOP=$LOOP_COUNT

            snapshot_running_vms

            # load config AFTER snapshot
            if [[ -f $CONFIG_FILE ]]; then
                source "$CONFIG_FILE"
            else
                DEP_VMS=""
                NON_DEP_VMS="$RUNNING_VMS"
            fi

            save_state
        ;;

        3)

	    log "Entering force shutdown stage"

            snapshot_running_vms

            FORCE_DONE=0

            CURRENT_VM=""
            NON_DEP_INDEX=0

            save_state

        ;;

        4)
            log "Entering host shutdown stage"
        ;;

    esac
}


### MAIN LOOP ###


log "Nutcracker $VERSION started"


while true; do

    load_state
    init_state_defaults

    read_ups

    if [[ $UPS_STATUS == "UNKNOWN" ]]; then

        ((UPS_FAIL_COUNT++))

        if (( UPS_FAIL_COUNT == UPS_WARN_FAIL )); then
            log "UPS communication lost"
        fi

        if (( UPS_FAIL_COUNT == UPS_CRIT_FAIL )); then
            log "UPS communication critical"
        fi

        #sleep "$LOOP_DELAY"
        #continue

    else

        UPS_FAIL_COUNT=0


        if [[ $STAGE -gt 0 ]] && [[ $OUTAGE_START -eq 0 ]]; then
            OUTAGE_START=$(now)
            save_state
        fi

        # handle startup during outage
        if [[ $STAGE -eq 0 ]] && [[ -n $UPS_STATUS ]] && [[ $UPS_STATUS != *OL* ]]; then

            log "UPS already on battery at startup"

            OUTAGE_START=$(now)

            set_stage 1

        fi


        case "$STAGE" in

            0)
                handle_normal
            ;;

            1)
                handle_outage_timer
            ;;

            2)
                handle_graceful
            ;;

            3)
                handle_force
            ;;

            4)
                handle_host
            ;;

            5)
                exit 0
            ;;

        esac

    fi

    ((LOOP_COUNT++))

    sleep "$LOOP_DELAY"

done
