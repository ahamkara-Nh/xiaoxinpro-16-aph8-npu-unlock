irq_snapshot(){
    local f n pattern='amdxdna|xdna|65:00.1'
    echo "IRQ snapshot $1"
    for f in "$NPU"/msi_irqs/*; do
        [[ -f $f ]] || continue
        n=${f##*/}
        [[ $n =~ ^[0-9]+$ ]] || continue
        echo "vector $n $(cat "$f")"
        pattern="$pattern|^[[:space:]]*$n:"
    done
    grep -Ei "$pattern" build/demo114/counts || grep -Ei 'MSI|mbox|mailbox' build/demo114/counts
}
direct_mode(){
    local path=build/demo114/mode debug=build/demo114/debug value
    [[ -r $path ]] || { echo "force_cmdlist unavailable"; return 1; }
    value=$(cat "$path")
    echo "force_cmdlist initial=$value"
    case $value in
        Y|1) echo 0 >"$path" || return 1 ;;
        N|0) ;;
        *) return 1 ;;
    esac
    value=$(cat "$path")
    echo "force_cmdlist effective=$value"
    [[ $value == N || $value == 0 ]] || return 1
    if [[ -w $debug ]]; then echo "module amdxdna +p" >"$debug" || echo "debug unavailable"; fi
    return 0
}

NPU=build/demo114
mkdir -p $NPU/msi_irqs
echo msix >$NPU/msi_irqs/77
echo '  77:  12 0 0 PCI-MSI channel0' >$NPU/counts
echo Y >$NPU/mode
direct_mode || exit 1
irq_snapshot test | grep -q channel0 || exit 2
echo unknown >$NPU/mode
if direct_mode; then exit 3; fi
echo passed
