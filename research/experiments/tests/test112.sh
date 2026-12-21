run_task(){
    local name=$1 marker=$2 pid rc elapsed=0
    shift 2
    echo "Testing XDNA $name" >/dev/null
    mock_compute "$@" >build/test112.log 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && (( elapsed < 30 )); do
        sleep 1
        ((++elapsed))
        if (( elapsed == 5 )); then
            cat build/test112.log
            save_log "v112_${name}_progress.txt" || echo "progress save failed"
        fi
    done
    if kill -0 "$pid" 2>/dev/null; then
        echo "NPU timeout"; kill -KILL "$pid"; rc=124
    else
        wait "$pid"; rc=$?
    fi
    cat build/test112.log
    echo "$name rc=$rc"
    :
    save_log "v112_${name}.txt" || return 1
    [[ $rc == 0 ]] && grep -qx "$marker" build/test112.log
}

save_log(){ return 0; }
mock_compute(){ echo "NPU_ADD_PASS 64/64"; return "$status"; }
status=3
if run_task add "NPU_ADD_PASS 64/64" --plus; then exit 1; fi
status=0
if run_task add "NPU_COMPUTE_PASS 8192/8192" --plus; then exit 1; fi
run_task add "NPU_ADD_PASS 64/64" --plus
