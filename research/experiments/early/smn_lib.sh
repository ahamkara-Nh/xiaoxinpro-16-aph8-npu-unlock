# ============================================================
# smn_lib.sh — общий слой доступа к SMN (source этот файл)
#
# Два пути доступа:
#  A) kernel-native debugfs (ПРЕДПОЧТИТЕЛЬНЫЙ):
#     ядро >= 6.15 + boot-параметр amd_smn_debugfs_enable
#     доступ синхронизирован ядерным мьютексом, есть детект
#     PCI error response. Файлы: /sys/kernel/debug/amd_smn/{node,address,value}
#  B) userspace setpci через 00:00.0 0x60/0x64 (fallback):
#     работает на любом ядре, но БЕЗ синхронизации с ядром.
#     На ядрах >= 6.15 ядро резервирует config space root complex
#     "exclusive" — userspace-запись всё равно ПРОХОДИТ (warn+taint
#     в dmesg, функционально не блокируется — проверено по pci-sysfs.c).
#
# Использование:  source ./smn_lib.sh   (нужен sudo/root)
# ============================================================

SMN_MODE=""
DFS_DIR=/sys/kernel/debug/amd_smn

smn_init() {
    # убедиться что debugfs смонтирован
    if [ ! -d /sys/kernel/debug ] || ! mountpoint -q /sys/kernel/debug 2>/dev/null; then
        sudo mount -t debugfs none /sys/kernel/debug 2>/dev/null
    fi
    if [ -d "$DFS_DIR" ]; then
        echo 0 | sudo tee "$DFS_DIR/node" >/dev/null 2>&1
        SMN_MODE="debugfs"
    else
        if ! command -v setpci >/dev/null; then
            echo "!! Нет ни debugfs amd_smn, ни setpci. Установи pciutils." >&2
            return 1
        fi
        SMN_MODE="setpci"
    fi
    echo "[smn] режим доступа: $SMN_MODE"
    if [ "$SMN_MODE" = "setpci" ]; then
        KV=$(uname -r)
        echo "[smn] ВНИМАНИЕ: fallback без ядерной синхронизации (ядро $KV)."
        echo "[smn] Риск гонки с k10temp/EDAC крайне мал на live usb, но ненулевой."
    fi
    return 0
}

# smn_read ADDRESS -> печатает 8-значное hex БЕЗ 0x (или пусто при ошибке)
smn_read() {
    local addr=$1 v
    if [ "$SMN_MODE" = "debugfs" ]; then
        echo "$addr" | sudo tee "$DFS_DIR/address" >/dev/null 2>&1
        v=$(sudo cat "$DFS_DIR/value" 2>/dev/null) || return 1
        # ядро вернёт ошибку чтения при PCI error response — значит v пусто
        [ -z "$v" ] && return 1
        printf '%08x' "$((v))"
    else
        sudo setpci -s 00:00.0 0x60.l=$addr 2>/dev/null
        sudo setpci -s 00:00.0 0x64.l 2>/dev/null
    fi
}

# smn_write ADDRESS VALUE — value без 0x или с 0x, без разницы
smn_write() {
    local addr=$1 val=$2
    if [ "$SMN_MODE" = "debugfs" ]; then
        echo "$addr" | sudo tee "$DFS_DIR/address" >/dev/null 2>&1
        echo "0x$val" | sudo tee "$DFS_DIR/value" >/dev/null 2>&1
        # note: запись тайнтит ядро (TAINT_CPU_OUT_OF_SPEC) — чисто косметически
    else
        sudo setpci -s 00:00.0 0x60.l=$addr 2>/dev/null
        sudo setpci -s 00:00.0 0x64.l=$val 2>/dev/null
    fi
}

# проверка осмысленности чтения: пусто или ffffffff = недоступно/PCI error
smn_sane() {
    local v=$1
    [ -n "$v" ] && [ "$v" != "ffffffff" ] && [ "$v" != "FFFFFFFF" ]
}
