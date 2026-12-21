direct(){
    local row count=0 rc
    mockpci >build/direct
    rc=$?
    cat build/direct
    [[ $rc == 0 ]] || return 1
    while IFS= read -r row; do
        [[ $row == *" header=80 MF=1 65:00.1=15021022 "*"controls=OK" ]] || return 1
        ((++count))
    done <build/direct
    [[ $count == 3 ]]
}
power_log(){
    local d f
    for d in "$BR" "$F0" "$NPU"; do
        if [[ ! -d $d ]]; then echo "$d absent"; continue; fi
        echo "$d"
        for f in power/control power/runtime_status power_state d3cold_allowed; do
            if [[ -r $d/$f ]]; then echo "$f=$(cat "$d/$f")"; fi
        done
    done
}
observe(){
    echo "PCI observation $1"
    power_log
    mockpci
    echo "raw status=$?"
    check 0x10135200 0x10001502
    check 0x1013a008 0x0079037f
    :
}
enumerate(){
    local BR=$P/0000:00:08.2 attempt
    local -a devices
    [[ -w $SCAN && $(cat "$F0/vendor") == 0x1022 && $(cat "$F0/device") == 0x14ec ]] || return 1
    echo "Ordinary bus 65 rescan"
    mockscan || return 1
    if [[ ! -d $NPU ]]; then
        echo "NPU absent after ordinary rescan"
        devices=("$P"/0000:65:*)
        [[ ${#devices[@]} == 1 && ${devices[0]} == "$F0" && ! -e $F0/driver &&
           $(cat "$F0/class") == 0x130000 && $(cat "$F0/enable") == 0 &&
           $(readlink -f "$F0") == */0000:00:08.2/0000:65:00.0 ]] || return 1
        power_log
        [[ $(cat "$BR/vendor") == 0x1022 && $(cat "$BR/device") == 0x14eb ]] || return 1
        # Keep port awake until this live session reboots.
        echo on >"$BR/power/control" || return 1
        [[ $(cat "$BR/power/control") == on ]] || return 1
        direct || return 1
        save_log v101_prescan.txt || return 1
        echo "Re-enumerating idle 65:00.0"
        mockremove || return 1
        observe removed
        for attempt in 1 2 3; do
            sleep "$attempt"
            echo "Bus 65 rescan attempt $attempt"
            mockscan || echo "rescan error"
            sleep 1
            observe "attempt-$attempt"
            [[ -d $F0 && -d $NPU ]] && break
            save_log "v101_retry$attempt.txt" || echo "retry log failed"
        done
    fi
    [[ -d $F0 && -d $NPU && $(cat "$F0/device") == 0x14ec && $(cat "$NPU/vendor") == 0x1022 &&
       $(cat "$NPU/device") == 0x1502 ]] || return 1
    echo "Kernel enumerated 1022:1502"
}
resources_ok(){
    local start end flags i=0 bars=0
    [[ -d $NPU/iommu_group && ! -L $NPU/driver && $(cat "$NPU/revision") == 0x00 ]] || return 1
    cat "$NPU/iommu_group/type" 2>/dev/null
    while read -r start end flags; do
        if (( flags & 0x200 )); then
            (( start > 0 && end >= start && !(flags & 0x30000000) )) || return 1
            ((++bars))
        fi
        ((++i == 6)) && break
    done <"$NPU/resource"
    echo "Assigned memory BARs=$bars"
    (( i == 6 && bars > 0 ))
}

check(){ :; }
readlink(){ echo "/mock/0000:00:08.2/0000:65:00.0"; }
mockpci(){ grep '^pass=' research/results/raw/v91_final.txt | tail -3; }
save_log(){ [[ $mode != nosave ]]; }
sleep(){ :; }
mockscan(){ if [[ $removed == 1 && $attempt == 2 || $mode == simple ]]; then mkdir -p "$NPU"; echo 0x1022 >"$NPU/vendor"; echo 0x1502 >"$NPU/device"; fi; return 0; }
mockremove(){ removed=1; }
for mode in simple retry busy nosave; do
 P=build/test101-$$-$mode
 mkdir -p "$P/0000:00:08.2/power"
 echo 0x1022 >"$P/0000:00:08.2/vendor"; echo 0x14eb >"$P/0000:00:08.2/device"
 F0=$P/0000:65:00.0
 NPU=$P/0000:65:00.1
 SCAN=$P/rescan
 mkdir -p "$F0"
 touch "$SCAN"
 echo 0x1022 >"$F0/vendor"; echo 0x14ec >"$F0/device"; echo 0x130000 >"$F0/class"; echo 0 >"$F0/enable"
 if [[ $mode == busy ]]; then touch "$F0/driver"; fi
 removed=0
 if enumerate; then
   [[ $mode == simple || $mode == retry ]] || exit 1
   mkdir -p "$NPU/iommu_group"
   echo 0x00 >"$NPU/revision"
   for i in {1..6}; do echo '0x1000 0x1fff 0x200'; done >"$NPU/resource"
   resources_ok || exit 2
   echo '0x0 0xfff 0x200' >"$NPU/resource"
   if resources_ok; then exit 3; fi
 else
   [[ $mode == busy || $mode == nosave ]] || exit 4
 fi
 if [[ $mode == retry ]]; then [[ $removed == 1 ]] || exit 5; else [[ $removed == 0 ]] || exit 6; fi
 echo "$mode passed"
done
