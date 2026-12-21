set -o pipefail
CFG=/sys/bus/pci/devices/0000:00:00.0/config
DFS=
cfg_read(){
    local v
    v=$(dd if="$CFG" bs=4 skip="$1" count=1 2>/dev/null | od -A n -t x4 | tr -d ' \n') || return 1
    [[ $v =~ ^[0-9a-f]{8}$ ]] || return 1
    echo "0x$v"
}
cfg_write(){
    local v=$2 bytes
    printf -v bytes '\\x%02x\\x%02x\\x%02x\\x%02x' "$((v&255))" "$(((v>>8)&255))" "$(((v>>16)&255))" "$(((v>>24)&255))"
    printf '%b' "$bytes" | dd of="$CFG" bs=4 seek="$1" count=1 conv=notrunc 2>/dev/null
}
read_smn(){
    if [[ -n $DFS ]]; then
        echo "$1" >"$DFS/address" && cat "$DFS/value"
    else
        cfg_write 24 "$1" && [[ $(cfg_read 24) == "$1" ]] && cfg_read 25
    fi
}
check(){
    local got
    got=$(read_smn "$1") || { echo "read error $1"; return 1; }
    echo "$1=$got expected=$2"
    [[ $got == "$2" ]]
}
enable_bit(){
    local target
    printf -v target '0x%08x' "$(($2 | $3))"
    check "$1" "$2" || return 1
    if [[ -n $DFS ]]; then
        [[ $(cat "$DFS/address") == "$1" ]] && echo "$target" >"$DFS/value" || return 1
    else
        [[ $(cfg_read 24) == "$1" ]] && cfg_write 25 "$target" || return 1
    fi
    check "$1" "$target"
}
baseline(){
    local model row count=0
    model=$(echo 83AR)
    echo "DMI model=$model"
    [[ $model == 83AR && $(cfg_read 0) == 0x14e81022 ]] || return 1
    mockpci >build/mock-baseline
    local status=$?
    cat build/mock-baseline
    [[ $status == 0 ]] || return 1
    while IFS= read -r row; do
        [[ $row == *" header=00 MF=0 65:00.1=ffffffff "*"controls=OK" ]] || return 1
        ((++count))
    done <build/mock-baseline
    [[ $count == 3 ]] || return 1
    :
    for d in build/no-dfs; do
        if [[ -f $d/value ]]; then DFS=$d; break; fi
    done
    echo "SMN path=${DFS:-PCI config 60/64}"
    if [[ -n $DFS ]]; then echo 0 >"$DFS/node" || return 1; fi
    check 0x0005d978 0xa0e0a324 && check 0x10135200 0x00001502 && check 0x1013a008 0x0079017f
}
save_before(){
    for n in 1 2 3 4; do save_log v9_before.txt && return 0; sleep 2; done
    return 1
}
experiment(){
    if ! baseline; then echo "STOP baseline mismatch or access failure"; return; fi
    if ! save_before; then echo "STOP cannot save baseline"; return; fi
    echo "NBIF enable"
    if enable_bit 0x10135200 0x00001502 0x10000000 && enable_bit 0x1013a008 0x0079017f 0x200; then
        echo "Both writes verified"
    else
        echo "STOP further writes - enable failed or partial"
    fi
    echo "Direct PCI immediately"
    mockpci
    echo "status=$?"
    save_log v9_after.txt || echo "checkpoint save failed"
    sleep 2
    echo "Direct PCI delayed"
    mockpci
    echo "status=$?"
    check 0x10135200 0x10001502
    check 0x1013a008 0x0079037f
    :
}

CFG=build/mock-cfg
: >"$CFG"
cfg_write 0 0x14e81022
[[ $(cfg_read 0) == 0x14e81022 ]] || exit 2
cfg_write 24 0x10135200
[[ $(cfg_read 24) == 0x10135200 ]] || exit 3
mockpci(){ grep '^pass=' research/results/raw/v8_final.txt; }
save_log(){ [[ $mode != nosave ]]; }
sleep(){ :; }
cfg_write(){
 if [[ $1 == 24 ]]; then echo "$2" >build/mock-index; else echo "$2" >>build/mock-writes; echo "$2" >"build/mock-$(cat build/mock-index)"; fi
}
cfg_read(){
 case $1 in
 0) echo 0x14e81022;;
 24) cat build/mock-index;;
 25) cat "build/mock-$(cat build/mock-index)";;
 esac
}
for mode in normal fail nosave; do
 : >build/mock-writes
 echo 0xa0e0a324 >build/mock-0x0005d978
 echo 0x00001502 >build/mock-0x10135200
 echo 0x0079017f >build/mock-0x1013a008
 if [[ $mode == fail ]]; then echo 0xffffffff >build/mock-0x10135200; fi
 experiment >build/mock-log
 if [[ $mode == normal ]]; then
   [[ $(cat build/mock-writes) == $'0x10001502\n0x0079037f' ]] && grep 'Both writes verified' build/mock-log || { cat build/mock-log; exit 4; }
 else
   [[ ! -s build/mock-writes ]] && grep STOP build/mock-log || exit 5
 fi
done
