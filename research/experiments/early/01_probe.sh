#!/bin/bash
# ============================================================
# 01_probe.sh — READ-ONLY снятие состояния NPU/IPU (ничего не меняет)
# Lenovo XiaoXinPro 16 APH8 (83AR), Ryzen 7 7840HS (Phoenix, Zen4)
#
# Запуск из Linux Live USB:
#   chmod +x *.sh
#   ./01_probe.sh 2>&1 | tee probe_result.txt
#
# Скрипт ТОЛЬКО читает. Никаких записей в железо.
# (записи в 0x60 — это индексный регистр, он не влияет на железо)
# ============================================================

cd "$(dirname "$0")"
source ./smn_lib.sh || exit 1

echo "=== NPU probe: $(date) ==="
echo

echo "--- ядро:"
uname -a
KMAJ=$(uname -r | cut -d. -f1); KMIN=$(uname -r | cut -d. -f2)
if [ "$KMAJ" -gt 6 ] || { [ "$KMAJ" -eq 6 ] && [ "$KMIN" -ge 15 ]; }; then
    echo "(ядро >= 6.15: debugfs amd_smn доступен с boot-параметром amd_smn_debugfs_enable)"
else
    echo "(ядро < 6.15: debugfs amd_smn отсутствует, будет использован setpci)"
fi
echo

echo "--- Secure Boot / lockdown state:"
cat /sys/kernel/security/lockdown 2>/dev/null || echo "(нет данных о lockdown)"
echo

smn_init || exit 1
echo

echo "--- root complex device 00:00.0:"
lspci -nn -s 00:00.0
echo

echo "--- текущие PCI-устройства AMD (для контроля):"
lspci -nn | grep -i "1022:" | head -30
echo

echo "--- поиск существующего NPU (1022:1502) — ожидаем ОТСУТСТВИЕ:"
lspci -nn -d 1022:1502 && echo "!! УЖЕ ВИДЕН?!" || echo "нет устройства 1022:1502 — как и ожидалось"
echo

echo "=== SMN-регистры ==="

V=$(smn_read 0x0005d978)
echo "SMN 0x0005d978  = $V   <- fuse/strap mirror; интересует бит 20 (маска 0x00100000)"
if smn_sane "$V"; then
    echo "                   бит20: $(( (16#$V & 0x00100000) >> 20 ))  (1 = IPU 'strapped off' по фьюзам, 0 = чисто)"
fi

V=$(smn_read 0x1013a008)
echo "SMN 0x1013a008  = $V   <- NBIF interrupt line enable; интересует бит 9 (маска 0x00000200)"
if smn_sane "$V"; then
    echo "                   бит9:  $(( (16#$V & 0x00000200) >> 9 ))  (0 = выключено BIOS'ом, 1 = включено)"
fi

V=$(smn_read 0x10135200)
echo "SMN 0x10135200  = $V   <- NBIF Dev1/Fun1 strap0; интересует бит 28 (маска 0x10000000)"
if smn_sane "$V"; then
    echo "                   бит28: $(( (16#$V & 0x10000000) >> 28 ))  (0 = функция скрыта, 1 = видна)"
fi
echo

echo "--- соседние strap-регистры для контекста:"
for a in 0x10135000 0x10135400 0x10134000 0x1013a000 0x1013a004 0x1013a00c; do
    echo "SMN $a = $(smn_read $a)"
done
echo

echo "--- контрольный регистр, который BIOS точно не трогает (качество канала):"
echo "SMN 0x5d970 = $(smn_read 0x0005d970)"
echo "SMN 0x5d97c = $(smn_read 0x0005d97c)"
echo

echo "--- драйверы xdna:"
lsmod 2>/dev/null | grep -i -E "amdxdna|xdna" || echo "(amdxdna не загружен — нормально для live usb)"
echo

echo "=== Готово. Пришли файл probe_result.txt обратно. ==="
