#!/bin/bash
# ============================================================
# 02_try_enable.sh — ЭКСПЕРИМЕНТ: попытка runtime-включения NPU
#
# ЗАПУСКАТЬ ТОЛЬКО после 01_probe.sh и анализа его результатов!
#
# ВНИМАНИЕ: этот скрипт ПИШЕТ в SMN-регистры процессора.
# Записи не persistent — после перезагрузки всё вернётся как было.
# Тем не менее: теоретически запись в неправильный регистр может
# повесить машину (лечится ресетом, данные на диске не пострадают).
#
# Что делает:
#   1) читает два целевых регистра
#   2) выставляет биты, которые BIOS снял при загрузке:
#        0x1013a008 bit 9  (NBIF interrupt line enable для IPU Dev1/Fun1)
#        0x10135200 bit 28 (NBIF strap0 function enable для IPU)
#   3) readback-верификация каждой записи
#   4) PCI rescan
#   5) проверяет, появилось ли устройство 1022:1502
# ============================================================

set -u
cd "$(dirname "$0")"
source ./smn_lib.sh || exit 1

echo "=== NPU runtime-enable experiment: $(date) ==="

if [ -f /sys/kernel/security/lockdown ]; then
    L=$(cat /sys/kernel/security/lockdown)
    echo "lockdown: $L"
    echo "$L" | grep -q "\[none\]" || {
        echo "!! Ядро в lockdown — запись будет заблокирована."
        echo "!! Выключи Secure Boot в BIOS setup и перезагрузись снова в live usb."
        exit 1
    }
fi

smn_init || exit 1

echo "--- ДО: состояние регистров"
A=$(smn_read 0x1013a008); echo "0x1013a008 = $A"
B=$(smn_read 0x10135200); echo "0x10135200 = $B"

if ! smn_sane "$A" || ! smn_sane "$B"; then
    echo "!! Чтение SMN не работает (пусто/ff). Доступ к SMN закрыт — стоп."
    echo "!! (в debugfs-режиме пустое значение = PCI error response — регистр недоступен)"
    exit 1
fi

# --- RMW: выставить нужные биты, не трогая остальные ---------
# reserved-биты не модифицируем: чистый read-modify-write
NA=$(printf '%08x' $(( 16#$A | 0x00000200 )))
NB=$(printf '%08x' $(( 16#$B | 0x10000000 )))

echo "--- пишем:"
echo "0x1013a008: $A -> $NA  (bit9 = 1)"
echo "0x10135200: $B -> $NB  (bit28 = 1)"

smn_write 0x1013a008 $NA
smn_write 0x10135200 $NB

echo "--- ПОСЛЕ: readback-верификация"
A2=$(smn_read 0x1013a008); echo "0x1013a008 = $A2"
B2=$(smn_read 0x10135200); echo "0x10135200 = $B2"

if [ "$A2" != "$NA" ] || [ "$B2" != "$NB" ]; then
    echo "!! Запись не применилась полностью (регистры read-only из x86 или защёлкнуты)."
    echo "!! Это означает hardware latch — runtime-путь невозможен, остаётся прошивка."
    echo "!! (расхождение: ожидали $NA/$NB, получили $A2/$B2)"
    exit 1
fi
echo "запись подтверждена readback'ом."

echo "--- PCI rescan..."
echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
sleep 2

echo "--- ищем NPU:"
lspci -nn -d 1022:1502 && {
    echo
    echo "==============================================="
    echo "  УСПЕХ!!! Устройство 1022:1502 появилось в PCI!"
    echo "  Runtime-включение работает."
    echo "==============================================="
    echo "--- дополнительная диагностика:"
    NPUADR=$(lspci -d 1022:1502 | awk '{print $1}' | head -1)
    lspci -vvv -s "$NPUADR" 2>/dev/null | head -40
    echo "--- dmesg хвост:"
    sudo dmesg | tail -15
} || {
    echo "устройство не появилось."
    echo "--- отладка: все устройства на root bus:"
    lspci -nn -s 00:
    echo "--- dmesg хвост:"
    sudo dmesg | tail -20
}
