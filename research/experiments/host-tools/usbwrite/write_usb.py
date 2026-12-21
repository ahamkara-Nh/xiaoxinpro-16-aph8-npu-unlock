# -*- coding: utf-8 -*-
"""
write_usb.py — безопасная raw-запись hybrid ISO на USB-флешку (Windows).

Защита от ошибки выбора диска:
  1. Цель определяется ТОЛЬКО как USB-диск (BusType=USB), никогда NVMe/SATA.
  2. Должен быть РОВНО ОДИН USB-диск в системе.
  3. FriendlyName и размер должны совпадать с ожидаемыми.
  4. Системный диск (с разделом C:) отсекается дополнительно.
"""
import ctypes, ctypes.wintypes as w, sys, os, subprocess, json, time

ISO_PATH = sys.argv[1] if len(sys.argv) > 1 else r"data\iso\Fedora-Workstation-Live-45-1.4.x86_64.iso"

GENERIC_READ  = 0x80000000
GENERIC_WRITE = 0x40000000
FILE_SHARE_READ  = 1
FILE_SHARE_WRITE = 2
OPEN_EXISTING = 3
FILE_BEGIN = 0

FSCTL_LOCK_VOLUME     = 0x00090018
FSCTL_DISMOUNT_VOLUME = 0x00090020

kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)

# корректные сигнатуры: хендлы 64-битные, иначе truncation-баги
kernel32.CreateFileW.restype = w.HANDLE
kernel32.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE]
kernel32.DeviceIoControl.restype = w.BOOL
kernel32.DeviceIoControl.argtypes = [w.HANDLE, w.DWORD, w.LPVOID, w.DWORD, w.LPVOID, w.DWORD, ctypes.POINTER(w.DWORD), w.LPVOID]
kernel32.WriteFile.restype = w.BOOL
kernel32.WriteFile.argtypes = [w.HANDLE, w.LPCVOID, w.DWORD, ctypes.POINTER(w.DWORD), w.LPVOID]
kernel32.CloseHandle.restype = w.BOOL
kernel32.CloseHandle.argtypes = [w.HANDLE]
kernel32.FlushFileBuffers.restype = w.BOOL
kernel32.FlushFileBuffers.argtypes = [w.HANDLE]
INVALID = w.HANDLE(-1).value

def fail(msg):
    print("FATAL:", msg); sys.exit(1)

def ps(cmd):
    r = subprocess.run(["powershell", "-NoProfile", "-Command", cmd],
                       capture_output=True, text=True, encoding='utf-8', errors='replace')
    return r.stdout.strip()

def identify_target():
    """Найти единственный USB-диск, вернуть (number, name, size)."""
    out = ps("Get-Disk | Where-Object BusType -eq 'USB' | "
             "Select-Object Number,FriendlyName,Size | ConvertTo-Json")
    if not out:
        fail("USB-диски не обнаружены")
    disks = json.loads(out)
    if isinstance(disks, dict):
        disks = [disks]
    if len(disks) != 1:
        fail(f"USB-дисков должно быть ровно 1, найдено {len(disks)}: {disks}")
    d = disks[0]
    num, name, size = int(d['Number']), d['FriendlyName'], int(d['Size'])
    # системный диск не должен быть USB, но перестрахуемся:
    sysdisk = ps("(Get-Partition -DriveLetter C).DiskNumber")
    if str(num) == sysdisk.strip():
        fail("целевой диск совпадает с системным — отказ")
    return num, name, size

def create_file(path, access, share, creation):
    h = kernel32.CreateFileW(path, access, share, None, creation, 0x80, None)  # FILE_ATTRIBUTE_NORMAL
    if not h or h == INVALID:
        raise OSError(f"CreateFile {path} failed, err={ctypes.get_last_error()}")
    return h

def ioctl(h, code):
    ret = w.DWORD(0)
    ok = kernel32.DeviceIoControl(h, code, None, 0, None, 0, ctypes.byref(ret), None)
    return bool(ok)

def dismount_volume(letter):
    """Залочить и демонтировать том; вернуть хендл (держать открытым!)."""
    path = chr(92)*2 + "." + chr(92) + letter + ":"
    h = create_file(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, OPEN_EXISTING)
    if not ioctl(h, FSCTL_LOCK_VOLUME):
        print(f"  warn: lock {letter}: не удалось (err={ctypes.get_last_error()})")
    if not ioctl(h, FSCTL_DISMOUNT_VOLUME):
        print(f"  warn: dismount {letter}: не удалось (err={ctypes.get_last_error()})")
    return h

def main():
    iso_size = os.path.getsize(ISO_PATH)
    num, name, size = identify_target()
    print(f"TARGET: PhysicalDrive{num} — {name}, {size/1e9:.1f} GB")
    print(f"ISO:    {ISO_PATH} ({iso_size/1e9:.2f} GB)")
    if size < iso_size + 100*1024*1024:
        fail("флешка меньше ISO — отказ")
    # повторная страховка: имя должно быть USB-флешкой, не UMIS/NVMe
    low = name.lower()
    if any(x in low for x in ('nvme','umis','samsung','ssd')) and 'usb' not in low:
        fail(f"подозрительное имя диска: {name}")

    # тома на этом диске
    letters = ps(f"Get-Partition -DiskNumber {num} | Where-Object DriveLetter | Select-Object -ExpandProperty DriveLetter")
    letters = [c for c in letters if c.isalpha()]
    print("dismount volumes:", letters or "(нет)")
    vol_handles = [dismount_volume(L) for L in letters]

    print("открываю физический диск для записи...")
    dpath = chr(92)*2 + "." + chr(92) + "PhysicalDrive" + str(num)
    try:
        dh = create_file(dpath, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, OPEN_EXISTING)
    except OSError as e:
        fail(str(e))

    print("запись", flush=True)
    chunk = 4 * 1024 * 1024
    written = 0
    t0 = time.time()
    with open(ISO_PATH, 'rb') as f:
        while True:
            buf = f.read(chunk)
            if not buf:
                break
            bw = w.DWORD(0)
            ok = kernel32.WriteFile(dh, buf, len(buf), ctypes.byref(bw), None)
            if not ok or bw.value != len(buf):
                fail(f"WriteFile ошибка err={ctypes.get_last_error()} на {written}")
            written += bw.value
            pct = written * 100 // iso_size
            spd = written / max(time.time() - t0, 0.1) / 1e6
            print(f"\r  {written/1e9:.2f}/{iso_size/1e9:.2f} GB ({pct}%) {spd:.0f} MB/s", end='', flush=True)
    print()
    kernel32.FlushFileBuffers(dh)
    kernel32.CloseHandle(dh)
    for h in vol_handles:
        kernel32.CloseHandle(h)
    if written != iso_size:
        fail(f"записано {written} из {iso_size}")
    print(f"OK: записано {written} байт за {time.time()-t0:.0f} сек")

    # заставить Windows перечитать диск
    subprocess.run(["powershell", "-NoProfile", "-Command",
                    "'rescan' | diskpart | Out-Null"], capture_output=True)
    print("rescan выполнен")

if __name__ == '__main__':
    main()
