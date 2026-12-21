ipu_limits(){
    local tom lo hi
    [[ -n $DFS && ! -e $NPU && ! -d /sys/module/amdxdna ]] || return 1
    [[ MDCN39WW == MDCN39WW ]] || return 1
    tom=$(cfg_read 36) || return 1
    lo=$(read_smn 0x13b10064) || return 1
    hi=$(read_smn 0x13b10068) || return 1
    [[ $tom == 0x60000000 && $lo == 0xa0000001 && $hi == 0x00000008 ]] || return 1
    check 0x13b10138 0x00000000 && check 0x18e0022c 0x00000000 &&
    check 0x18e00210 0x00000000 && check 0x18e0021c 0x00000000 &&
    check 0x18e00220 0x00000000 && check 0x10135200 0x00001502 || return 1
    save_log v117_prelimits.txt || return 1
    # Stage upper word before setting TOM2 enable. Target remains hidden.
    enable_bit 0x18e00210 0x00000000 "$tom" &&
    enable_bit 0x18e00220 0x00000000 "$hi" &&
    enable_bit 0x18e0021c 0x00000000 "$lo" || return 1
    check 0x18e00210 "$tom" && check 0x18e00220 "$hi" &&
    check 0x18e0021c "$lo" && save_log v117_limits.txt
}

DFS=mock
NPU=build/no-npu
cfg_read(){ echo 0x60000000; }
read_smn(){ if [[ $1 == 0x13b10064 ]]; then echo 0xa0000001; else echo 0x00000008; fi; }
save_log(){ [[ $mode != nosave ]]; }
declare -A regs
check(){ [[ ${regs[$1]:-0x00000000} == "$2" ]]; }
enable_bit(){ check "$1" "$2" || return 1; regs[$1]=$3; ((++writes)); [[ $mode != failure ]]; }
for mode in normal changed nosave failure; do
    regs=(); regs[0x10135200]=0x00001502; writes=0
    if [[ $mode == changed ]]; then regs[0x18e00220]=0x00000001; fi
    if ipu_limits; then
        [[ $mode == normal && $writes == 3 ]] || exit 1
    else
        [[ $mode == failure && $writes == 1 || $mode != normal && $writes == 0 ]] || exit 2
    fi
    echo "$mode writes=$writes"
done
