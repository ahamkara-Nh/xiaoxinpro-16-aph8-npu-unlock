save_log(){
    local dev snapshot=snapshot
    cp "$RES" "$snapshot" || return 1
    for dev in mockdev; do
        [ -f "$dev" ] || continue
        [ "$(blkid -s LABEL -o value "$dev")" = NPU-EXP ] || continue
        mount -t vfat -o rw "$dev" mockusb || continue
        if [ -f mockusb/initrd-npu-v8.img ] && [ -f mockusb/PROCHTI_MENYA.txt ] &&
           cp "$snapshot" "mockusb/$1" && mockbox sync; then
            umount mockusb || return 1
            mount -t vfat -o ro "$dev" mockusb || return 1
            if mockbox cmp "$snapshot" "mockusb/$1"; then
                umount mockusb && return 0
                return 1
            fi
        fi
        umount mockusb || return 1
    done
    return 1
}


set -e
mkdir -p build/mock91/mockusb
cd build/mock91
touch mockdev mockusb/initrd-npu-v8.img mockusb/PROCHTI_MENYA.txt
RES=log
cp research/results/raw/v9-first-v9_final.txt log
blkid(){ echo NPU-EXP; }
mockbox(){
 if [[ $1 == sync ]]; then [[ $mode != badsync ]]; return; fi
 [[ $1 == cmp && $state == ro ]] && cmp "$2" "$3"
}
mount(){
 state=$4
 if [[ $state == ro && $mode == corrupt ]]; then echo invalid >>mockusb/v91_before.txt; fi
 return 0
}
umount(){ state=none; }
for mode in normal badsync corrupt; do
 if save_log v91_before.txt; then [[ $mode == normal ]]; else [[ $mode != normal ]]; fi
 [[ $state == none ]]
 echo "$mode passed"
done
